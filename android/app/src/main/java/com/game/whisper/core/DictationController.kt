package com.game.whisper.core

import com.game.whisper.audio.AudioRecorder
import com.game.whisper.audio.WavEncoder
import com.game.whisper.stt.SttClient
import com.game.whisper.stt.SttFailure
import com.game.whisper.stt.SttResult
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.coroutines.cancellation.CancellationException

/**
 * The dictation state machine (spec 2.3). Owns no Android types: recording,
 * transcription, polish and text insertion all arrive through interfaces, so the
 * whole flow is unit-testable on the JVM.
 *
 * Threading: all public methods must be called on the main thread (the IME does
 * this); [scope] is expected to be main-dispatched and is cancelled by the caller.
 */
class DictationController(
    private val recorder: AudioRecorder,
    private val stt: (SttProvider) -> SttClient,
    private val cleanup: CleanupClient?,
    private val textSink: TextSink,
    private val scope: CoroutineScope,
    private val clock: Clock = SystemClock,
    private val language: () -> Language = { Language.AUTO },
    private val sttProvider: () -> SttProvider = { SttProvider.DEFAULT },
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val messageDurationMs: Long = MESSAGE_MS,
    private val shortMessageDurationMs: Long = SHORT_MESSAGE_MS
) {

    private val _state = MutableStateFlow<DictationState>(DictationState.Idle)
    val state: StateFlow<DictationState> = _state.asStateFlow()

    private var recordingStartedAtMs = 0L
    private var recordingProvider: SttProvider = SttProvider.DEFAULT
    private var fieldGeneration = 0
    private var recordingGeneration = -1
    private var pendingText: String? = null

    private var levelJob: Job? = null
    private var workJob: Job? = null
    private var messageJob: Job? = null

    // ---- Public API -------------------------------------------------------

    /**
     * One tap: idle/message → start recording; recording → stop and transcribe;
     * transcribing/cleaning → ignored (brief 12 replaced the old down/up pair with
     * this single action, so the same gesture that opens the mic also sends it).
     */
    fun onMicTap() {
        when (_state.value) {
            is DictationState.Recording -> {
                finishRecording(applyMinimumDuration = true)
            }
            is DictationState.Transcribing, is DictationState.Cleaning -> Unit
            is DictationState.Idle, is DictationState.Message, is DictationState.Inserting ->
                startRecording()
        }
    }

    private fun startRecording() {
        val current = _state.value
        if (current is DictationState.Recording || current is DictationState.Transcribing ||
            current is DictationState.Cleaning
        ) {
            return
        }
        messageJob?.cancel()
        messageJob = null

        if (!recorder.start()) {
            showMessage(UiMessage.MIC_BUSY)
            return
        }

        recordingStartedAtMs = clock.nowMs()
        recordingProvider = sttProvider()
        recordingGeneration = fieldGeneration
        _state.value = DictationState.Recording(0f)

        levelJob?.cancel()
        levelJob = scope.launch {
            while (true) {
                val level = recorder.level
                val currentState = _state.value
                if (currentState is DictationState.Recording) {
                    _state.value = DictationState.Recording(level.coerceIn(0f, 1f))
                }
                delay(LEVEL_POLL_MS)

                // Spec 2.5: at the capture cap, stop and transcribe right away even
                // though the owner may tap again. The later tap then finds the state no
                // longer Recording and does nothing (brief 12).
                if (_state.value is DictationState.Recording &&
                    recorder.elapsedMs >= recorder.maxDurationMs
                ) {
                    // Leave levelJob alone here: we are running inside it, and
                    // cancelling ourselves would also cancel the transcription that
                    // finishRecording() is about to start on `scope`.
                    levelJob = null
                    finishRecording(applyMinimumDuration = false)
                    return@launch
                }
            }
        }
    }

    /**
     * Drops the take in flight: stops the recorder, throws the samples away, cancels
     * the level job and goes to [DictationState.Idle]. The IME calls it when the
     * keyboard disappears, so the microphone never stays open while the owner cannot
     * see the keyboard (brief 12).
     *
     * Does nothing unless the controller is Recording: a transcription or a clean-up
     * already in flight is not a "take" any more and its result is still delivered.
     */
    fun cancelRecording() {
        if (_state.value !is DictationState.Recording) return

        levelJob?.cancel()
        levelJob = null

        // The recorder raises no events: stop() is the only way of closing the mic.
        try {
            recorder.stop()
        } catch (e: RuntimeException) {
            // A recorder that failed to stop is still a recorder we must not keep
            // using; the state below is what the UI shows either way.
        }

        // Drop any pending "tap to paste" text too: it belonged to the take the
        // owner just cancelled.
        pendingText = null
        _state.value = DictationState.Idle
    }

    /**
     * The focused field changed (or input ended). Results that arrive late are no
     * longer inserted; anything pending for "tap to paste" is dropped.
     */
    fun onFieldChanged() {
        fieldGeneration++
        pendingText = null
        if (_state.value is DictationState.Message) {
            messageJob?.cancel()
            messageJob = null
            _state.value = DictationState.Idle
        }
    }

    /** Commits the held text after the user tapped the status line. */
    fun onTapToPaste() {
        val text = pendingText ?: return
        val current = _state.value
        if (current !is DictationState.Message || current.message != UiMessage.TAP_TO_PASTE) return
        pendingText = null
        insert(text)
    }

    fun onMicPermissionMissing() {
        if (_state.value is DictationState.Recording) return
        showMessage(UiMessage.NO_MIC_PERMISSION)
    }

    // ---- Internals --------------------------------------------------------

    /**
     * Stops the recorder and either discards the take or starts transcription.
     *
     * [applyMinimumDuration] is false for the 120 s cap: that take is by definition
     * long, and it must still be transcribed even if the clock did not move
     * (spec 2.5 "stop and transcribe what was recorded right away").
     *
     * Called by `onMicTap()` (a tap while Recording) and by the cap. The state check
     * lives in those callers, so this function may be called directly by tests.
     */
    private fun finishRecording(applyMinimumDuration: Boolean) {
        levelJob?.cancel()
        levelJob = null
        val elapsed = clock.nowMs() - recordingStartedAtMs
        val samples = try {
            recorder.stop()
        } catch (e: RuntimeException) {
            ShortArray(0)
        }

        val tooShort = applyMinimumDuration && elapsed < MIN_RECORDING_MS
        if (tooShort || samples.isEmpty()) {
            _state.value = DictationState.Idle
            return
        }

        startWork(samples, recordingGeneration, recordingProvider)
    }

    private fun startWork(samples: ShortArray, generation: Int, provider: SttProvider) {
        workJob?.cancel()
        workJob = scope.launch {
            _state.value = DictationState.Transcribing
            val wav = WavEncoder.encode(samples)
            val currentLanguage = language()

            val client = stt(provider)
            val transcriptResult = try {
                withContext(ioDispatcher) { client.transcribe(wav, currentLanguage) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                SttResult.Failure(SttFailure.Network)
            }

            when (transcriptResult) {
                is SttResult.Failure -> {
                    showFailure(transcriptResult.failure)
                    return@launch
                }
                is SttResult.Empty -> {
                    showMessage(UiMessage.NO_SPEECH, shortMessage = true)
                    return@launch
                }
                is SttResult.Text -> {
                    val raw = transcriptResult.value
                    if (raw.isBlank()) {
                        showMessage(UiMessage.NO_SPEECH, shortMessage = true)
                        return@launch
                    }
                    val polished = polish(raw, currentLanguage)
                    deliver(polished, generation)
                }
            }
        }
    }

    private suspend fun polish(raw: String, currentLanguage: Language): String {
        val client = cleanup ?: return raw
        _state.value = DictationState.Cleaning
        val cleaned = try {
            withContext(ioDispatcher) { client.clean(raw, currentLanguage) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            null
        }
        return if (cleaned.isNullOrBlank()) raw else cleaned
    }

    private fun deliver(text: String, generation: Int) {
        if (generation != fieldGeneration) {
            pendingText = text
            _state.value = DictationState.Message(UiMessage.TAP_TO_PASTE, pendingText = text)
            return
        }
        insert(text)
    }

    private fun insert(text: String) {
        _state.value = DictationState.Inserting
        val needsSpace = textShouldGetLeadingSpace(text, textSink.charBeforeCursor())
        try {
            textSink.insert(if (needsSpace) " " + text else text)
        } catch (e: RuntimeException) {
            _state.value = DictationState.Idle
            return
        }
        _state.value = DictationState.Idle
    }

    private fun showFailure(failure: SttFailure) {
        val provider = recordingProvider.displayName
        when (failure) {
            SttFailure.MissingKey -> showMessage(UiMessage.MISSING_KEY, providerName = provider)
            SttFailure.KeyRejected -> showMessage(UiMessage.KEY_REJECTED, providerName = provider)
            SttFailure.Quota -> showMessage(UiMessage.QUOTA, providerName = provider)
            SttFailure.RateLimited -> showMessage(UiMessage.RATE_LIMITED, providerName = provider)
            SttFailure.Network -> showMessage(UiMessage.NETWORK)
            SttFailure.Timeout -> showMessage(UiMessage.TIMEOUT, providerName = provider)
            SttFailure.BadResponse -> showMessage(UiMessage.BAD_RESPONSE, providerName = provider)
            is SttFailure.Http -> showMessage(
                UiMessage.HTTP_ERROR,
                httpCode = failure.code,
                providerName = provider
            )
        }
    }

    private fun showMessage(
        message: UiMessage,
        shortMessage: Boolean = false,
        httpCode: Int? = null,
        providerName: String? = null
    ) {
        _state.value = DictationState.Message(
            message = message,
            httpCode = httpCode,
            providerName = providerName
        )
        scheduleMessageClear(shortMessage)
    }

    private fun scheduleMessageClear(shortMessage: Boolean) {
        messageJob?.cancel()
        messageJob = scope.launch {
            delay(if (shortMessage) shortMessageDurationMs else messageDurationMs)
            _state.value = DictationState.Idle
        }
    }

    companion object {
        const val MIN_RECORDING_MS: Long = 300L
        const val MESSAGE_MS: Long = 4_000L
        const val SHORT_MESSAGE_MS: Long = 1_500L
        private const val LEVEL_POLL_MS: Long = 60L

        /**
         * A leading space is added when the character before the cursor is a letter
         * or a digit (spec 2.3, step 6). Avoids gluing text onto a previous word
         * while leaving punctuation and field starts alone.
         */
        fun textShouldGetLeadingSpace(text: String, charBefore: Char?): Boolean {
            if (text.isEmpty()) return false
            val before = charBefore ?: return false
            return before.isLetterOrDigit()
        }
    }
}
