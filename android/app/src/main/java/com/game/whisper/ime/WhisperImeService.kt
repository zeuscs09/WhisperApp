package com.game.whisper.ime

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.ImageButton
import android.widget.TextView
import androidx.core.content.ContextCompat
import com.game.whisper.R
import com.game.whisper.SettingsActivity
import com.game.whisper.audio.AndroidAudioRecorder
import com.game.whisper.audio.AudioRecorder
import com.game.whisper.core.DictationController
import com.game.whisper.core.DictationState
import com.game.whisper.core.SttProvider
import com.game.whisper.core.SystemClock
import com.game.whisper.core.TextSink
import com.game.whisper.core.UiMessage
import com.game.whisper.settings.AppSettings
import com.game.whisper.settings.KeystoreSecretStore
import com.game.whisper.settings.SecretStore
import com.game.whisper.stt.ElevenLabsSttClient
import com.game.whisper.stt.GeminiSttClient
import com.game.whisper.stt.HttpTransport
import com.game.whisper.stt.SttClient
import com.game.whisper.stt.UrlConnectionTransport
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/**
 * The keyboard (spec 2.2/2.3, brief 04; tap to talk since brief 12). Inflates
 * [R.layout.keyboard]: a status row (waveform / spinner / message), a 96dp mic with a
 * level ring (one tap starts, the next tap stops and sends), a hint line and a bottom
 * row of icon keys. All dictation logic lives in [DictationController].
 *
 * The microphone never stays open while the keyboard is hidden: [onWindowHidden]
 * and [onDestroy] drop a take in flight.
 */
class WhisperImeService : InputMethodService() {

    private lateinit var scope: CoroutineScope
    private lateinit var settings: AppSettings
    private lateinit var secretStore: SecretStore
    private lateinit var transport: HttpTransport
    private lateinit var recorder: AudioRecorder
    private lateinit var controller: DictationController
    private lateinit var imeTextSink: ImeTextSink

    private var keyboardView: View? = null
    private var statusWaveform: WaveformView? = null
    private var statusProgress: View? = null
    private var statusProgressText: TextView? = null
    private var statusLine: TextView? = null
    private var micRing: LevelRingView? = null
    private var micButton: ImageButton? = null
    private var hintText: TextView? = null
    private var settingsButton: ImageButton? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var repeatRunnable: Runnable? = null

    private var lastEditorInfo: EditorInfo? = null

    override fun onCreate() {
        super.onCreate()
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        settings = AppSettings(this)
        secretStore = KeystoreSecretStore(this)
        transport = UrlConnectionTransport()
        recorder = AndroidAudioRecorder(this)
        imeTextSink = ImeTextSink(this)
        controller = DictationController(
            recorder = recorder,
            // Built per dictation so switching provider in Settings takes effect
            // without restarting the keyboard (brief 05).
            stt = { provider -> buildSttClient(provider) },
            cleanup = null, // brief 2+
            textSink = imeTextSink,
            scope = scope,
            clock = SystemClock,
            language = { settings.language },
            sttProvider = { settings.sttProvider }
        )
        observeState()
    }

    override fun onCreateInputView(): View {
        val view = layoutInflater.inflate(R.layout.keyboard, null)

        val waveform = view.findViewById<WaveformView>(R.id.status_waveform)
        val progress = view.findViewById<View>(R.id.status_progress)
        val progressText = view.findViewById<TextView>(R.id.status_progress_text)
        val status = view.findViewById<TextView>(R.id.status_line)
        val ring = view.findViewById<LevelRingView>(R.id.mic_ring)
        val mic = view.findViewById<ImageButton>(R.id.key_mic)
        val hint = view.findViewById<TextView>(R.id.hint_text)
        val globe = view.findViewById<ImageButton>(R.id.key_globe)
        val space = view.findViewById<ImageButton>(R.id.key_space)
        val backspace = view.findViewById<ImageButton>(R.id.key_backspace)
        val enter = view.findViewById<ImageButton>(R.id.key_enter)
        val gear = view.findViewById<ImageButton>(R.id.key_settings)

        wireMic(mic)
        wireTapKey(space) { commitSpace() }
        wireBackspace(backspace)
        wireTapKey(enter) { performEnter() }
        wireTapKey(globe) { switchKeyboard() }
        wireSettings(gear)

        keyboardView = view
        statusWaveform = waveform
        statusProgress = progress
        statusProgressText = progressText
        statusLine = status
        micRing = ring
        micButton = mic
        hintText = hint
        settingsButton = gear

        // Re-apply the last known state so a re-inflated view is not blank.
        render(controller.state.value)
        return view
    }

    override fun onStartInput(info: EditorInfo, restarting: Boolean) {
        super.onStartInput(info, restarting)
        val previous = lastEditorInfo
        val sameField = previous != null &&
            previous.fieldId == info.fieldId &&
            previous.packageName == info.packageName
        if (!restarting && !sameField) {
            controller.onFieldChanged()
        }
        lastEditorInfo = info
    }

    override fun onFinishInput() {
        super.onFinishInput()
        controller.onFieldChanged()
        lastEditorInfo = null
    }

    /**
     * The keyboard window went away (the owner switched apps or touched the
     * microphone elsewhere). Its view may be thrown away, so a take still running
     * here would keep the mic open with no way to stop it — drop it (brief 12).
     *
     * A *field* switch while the keyboard stays visible does not come through here;
     * that keeps the old behaviour (the take runs on; a result that arrives after the
     * switch is offered as "Tap to paste" by [DictationController.onFieldChanged]).
     */
    override fun onWindowHidden() {
        controller.cancelRecording()
        super.onWindowHidden()
    }

    override fun onDestroy() {
        cancelRepeat()
        // Stop any take before the scope dies, so the recorder releases the mic.
        controller.cancelRecording()
        scope.cancel()
        recorder.stop()
        keyboardView = null
        statusWaveform = null
        statusProgress = null
        statusProgressText = null
        statusLine = null
        micRing = null
        micButton = null
        hintText = null
        settingsButton = null
        super.onDestroy()
    }

    // ---- Key wiring -------------------------------------------------------

    /**
     * The mic: one tap starts a take, the next one stops and sends it (brief 12).
     * A click listener (not a touch listener) so TalkBack's "double-tap to activate"
     * and switch access go through the same path; the haptic fires on every tap.
     * The permission check and the "open Settings" offer are unchanged.
     */
    private fun wireMic(mic: ImageButton) {
        // Keep the click listener accessible to TalkBack: the action is announced from
        // the content description, which the state rendering keeps in step.
        mic.setOnClickListener { view ->
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            if (!hasMicPermission()) {
                controller.onMicPermissionMissing()
                showSettings()
                return@setOnClickListener
            }
            // A new take starts from an empty level history; the state render pushes
            // the levels of the take in progress.
            if (controller.state.value !is DictationState.Recording) {
                statusWaveform?.clearLevels()
            }
            controller.onMicTap()
        }
    }

    /**
     * A plain key: haptic tap on DOWN, the action on click (so the ripple and
     * press state stay the framework's job). Returning false from the touch
     * listener lets the button itself still receive the gesture.
     */
    @SuppressLint("ClickableViewAccessibility")
    private fun wireTapKey(key: View, action: () -> Unit) {
        key.setOnTouchListener { view, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            }
            false
        }
        key.setOnClickListener { action() }
    }

    /**
     * Backspace: haptic on down, delete on down, then repeat after 400 ms and
     * every 60 ms until UP/CANCEL. Selection deleting is unchanged.
     */
    @SuppressLint("ClickableViewAccessibility")
    private fun wireBackspace(key: View) {
        key.setOnTouchListener { view, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    deleteBackward()
                    scheduleRepeat()
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    cancelRepeat()
                    true
                }
                else -> false
            }
        }
    }

    /**
     * The settings gear (brief 07): 48dp touch target over the status row's right
     * end, haptic on press, opens Settings. Disabled while a dictation is running so
     * a stray tap cannot interrupt it; [render] owns that state.
     */
    @SuppressLint("ClickableViewAccessibility")
    private fun wireSettings(gear: ImageButton) {
        gear.setOnTouchListener { view, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            }
            false
        }
        gear.setOnClickListener { showSettings() }
    }

    private fun scheduleRepeat() {
        cancelRepeat()
        val runnable = object : Runnable {
            override fun run() {
                deleteBackward()
                mainHandler.postDelayed(this, REPEAT_INTERVAL_MS)
            }
        }
        repeatRunnable = runnable
        mainHandler.postDelayed(runnable, REPEAT_DELAY_MS)
    }

    private fun cancelRepeat() {
        repeatRunnable?.let { mainHandler.removeCallbacks(it) }
        repeatRunnable = null
    }

    /** Creates the client for [provider], reading its own key and model id. */
    private fun buildSttClient(provider: SttProvider): SttClient = when (provider) {
        SttProvider.ELEVENLABS -> ElevenLabsSttClient(
            transport = transport,
            keyProvider = { secretStore.get(SecretStore.KEY_ELEVENLABS) },
            modelId = { settings.sttModelId(SttProvider.ELEVENLABS) }
        )
        SttProvider.GEMINI -> GeminiSttClient(
            transport = transport,
            keyProvider = { secretStore.get(SecretStore.KEY_GEMINI) },
            modelId = { settings.sttModelId(SttProvider.GEMINI) }
        )
    }

    // ---- State rendering --------------------------------------------------

    private fun observeState() {
        scope.launch {
            controller.state.collectLatest { state -> render(state) }
        }
    }

    private fun render(state: DictationState) {
        val mic = micButton ?: return
        val ring = micRing ?: return
        val hint = hintText ?: return
        val waveform = statusWaveform ?: return
        val progress = statusProgress ?: return
        val progressText = statusProgressText ?: return
        val message = statusLine ?: return

        // The gear is interactive only when no dictation is in flight (brief 07).
        setSettingsEnabled(
            state !is DictationState.Recording &&
                state !is DictationState.Transcribing &&
                state !is DictationState.Cleaning
        )

        // Everything hidden by default; each branch reveals what it needs.
        waveform.visibility = View.GONE
        progress.visibility = View.GONE
        message.visibility = View.GONE

        when (state) {
            is DictationState.Idle, is DictationState.Inserting -> {
                setMicIdle(mic, ring)
                hint.visibility = View.VISIBLE
                hint.setText(R.string.hint_tap_to_talk)
                hint.setTextColor(ContextCompat.getColor(this, R.color.hint_text))
                setMicAction(mic, R.string.cd_mic_start)
            }

            is DictationState.Recording -> {
                setMicRecording(mic, ring, state.level)
                waveform.visibility = View.VISIBLE
                waveform.pushLevel(state.level)
                hint.visibility = View.VISIBLE
                hint.setText(R.string.hint_tap_to_stop)
                hint.setTextColor(ContextCompat.getColor(this, R.color.primary))
                setMicAction(mic, R.string.cd_mic_stop)
            }

            is DictationState.Transcribing -> {
                setMicBusy(mic, ring)
                progress.visibility = View.VISIBLE
                progressText.setText(R.string.status_transcribing)
                // Keep the hint's height but show no text.
                hint.visibility = View.INVISIBLE
            }

            is DictationState.Cleaning -> {
                setMicBusy(mic, ring)
                progress.visibility = View.VISIBLE
                progressText.setText(R.string.status_cleaning)
                hint.visibility = View.INVISIBLE
            }

            is DictationState.Message -> {
                setMicIdle(mic, ring)
                message.visibility = View.VISIBLE
                message.text = messageText(state)
                message.setTextColor(ContextCompat.getColor(this, R.color.error_text))
                message.setOnClickListener { handleMessageTap(state) }
                hint.visibility = View.VISIBLE
                hint.setText(R.string.hint_tap_to_talk)
                hint.setTextColor(ContextCompat.getColor(this, R.color.hint_text))
                setMicAction(mic, R.string.cd_mic_start)
            }
        }
    }

    /**
     * What a tap on the mic does right now, in words, for TalkBack ("Start dictation" /
     * "Stop dictation"). It replaces the layout's plain `cd_mic` label, so the strings
     * name the action rather than the icon.
     */
    private fun setMicAction(mic: ImageButton, labelRes: Int) {
        mic.contentDescription = getString(labelRes)
    }

    /** Gear alpha: 70% normally, 40% and non-clickable while dictating. */
    private fun setSettingsEnabled(enabled: Boolean) {
        val gear = settingsButton ?: return
        gear.isEnabled = enabled
        gear.isClickable = enabled
        gear.alpha = if (enabled) GEAR_ALPHA else GEAR_ALPHA_DISABLED
        // Hidden (not just dimmed) while busy: the waveform runs the full row width and
        // the dimmed gear sat on top of its right end.
        gear.visibility = if (enabled) View.VISIBLE else View.INVISIBLE
    }

    private fun setMicIdle(mic: ImageButton, ring: LevelRingView) {
        mic.isClickable = true
        mic.isEnabled = true
        mic.scaleX = 1f
        mic.scaleY = 1f
        mic.alpha = 1f
        tintMicBackground(mic, R.color.primary)
        mic.setImageResource(R.drawable.ic_mic)
        mic.imageTintList = ColorStateList.valueOf(ContextCompat.getColor(this, R.color.on_primary))
        ring.reset()
    }

    private fun setMicRecording(mic: ImageButton, ring: LevelRingView, level: Float) {
        mic.isClickable = true
        mic.isEnabled = true
        mic.alpha = 1f
        mic.scaleX = RECORDING_SCALE
        mic.scaleY = RECORDING_SCALE
        // Recording keeps the brand green; the glyph (stop square) and the level ring carry
        // the state, so it never depends on a colour change alone.
        tintMicBackground(mic, R.color.primary)
        mic.setImageResource(R.drawable.ic_stop)
        mic.imageTintList = ColorStateList.valueOf(ContextCompat.getColor(this, R.color.on_primary))
        ring.setLevel(level)
    }

    private fun setMicBusy(mic: ImageButton, ring: LevelRingView) {
        mic.isClickable = false
        mic.isEnabled = false
        mic.scaleX = 1f
        mic.scaleY = 1f
        mic.alpha = BUSY_ALPHA
        tintMicBackground(mic, R.color.primary)
        mic.setImageResource(R.drawable.ic_mic)
        mic.imageTintList = ColorStateList.valueOf(ContextCompat.getColor(this, R.color.on_primary))
        ring.reset()
    }

    /** The mic circle is an oval shape drawable; recolour its solid fill in place. */
    private fun tintMicBackground(mic: ImageButton, colorRes: Int) {
        val background = mic.background
        if (background is GradientDrawable) {
            background.setColor(ContextCompat.getColor(this, colorRes))
        } else {
            mic.setBackgroundResource(R.drawable.bg_mic_circle)
            (mic.background as? GradientDrawable)?.setColor(ContextCompat.getColor(this, colorRes))
        }
    }

    private fun messageText(state: DictationState.Message): String {
        val provider = state.providerName ?: settings.sttProvider.displayName
        return messageTextFor(state, provider)
    }

    private fun messageTextFor(state: DictationState.Message, provider: String): String = when (state.message) {
        UiMessage.MISSING_KEY -> getString(R.string.status_missing_key, provider)
        UiMessage.KEY_REJECTED -> getString(R.string.status_key_rejected, provider)
        // Gemini reports quota problems through billing wording, which reads
        // differently from ElevenLabs' "out of credits" (brief 05).
        UiMessage.QUOTA -> if (provider == SttProvider.GEMINI.displayName) {
            getString(R.string.status_quota_gemini, provider)
        } else {
            getString(R.string.status_quota, provider)
        }
        UiMessage.RATE_LIMITED -> getString(R.string.status_rate_limited, provider)
        UiMessage.HTTP_ERROR -> getString(R.string.status_http_error, provider, state.httpCode ?: 0)
        UiMessage.NETWORK -> getString(R.string.status_network)
        UiMessage.TIMEOUT -> getString(R.string.status_timeout, provider)
        UiMessage.BAD_RESPONSE -> getString(R.string.status_bad_response, provider)
        UiMessage.NO_MIC_PERMISSION -> getString(R.string.status_no_mic_permission)
        UiMessage.MIC_BUSY -> getString(R.string.status_mic_busy)
        UiMessage.NO_SPEECH -> getString(R.string.status_no_speech)
        UiMessage.TAP_TO_PASTE -> getString(R.string.status_tap_to_paste)
        UiMessage.LISTENING -> getString(R.string.status_listening)
        UiMessage.TRANSCRIBING -> getString(R.string.status_transcribing)
        UiMessage.CLEANING -> getString(R.string.status_cleaning)
    }

    private fun handleMessageTap(state: DictationState.Message) {
        when (state.message) {
            UiMessage.TAP_TO_PASTE -> controller.onTapToPaste()
            UiMessage.NO_MIC_PERMISSION, UiMessage.MISSING_KEY -> showSettings()
            else -> Unit
        }
    }

    // ---- Keys -------------------------------------------------------------

    private fun commitSpace() {
        currentInputConnection?.commitText(" ", 1)
    }

    private fun deleteBackward() {
        val connection = currentInputConnection ?: return
        val selected = connection.getSelectedText(0)
        if (!selected.isNullOrEmpty()) {
            connection.commitText("", 1)
        } else {
            connection.deleteSurroundingText(1, 0)
        }
    }

    private fun performEnter() {
        val connection = currentInputConnection ?: return
        val info = currentInputEditorInfo
        val action = info?.imeOptions?.and(EditorInfo.IME_MASK_ACTION) ?: EditorInfo.IME_ACTION_NONE
        val noEnterAction = info?.imeOptions?.and(EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0

        val handled = if (!noEnterAction && action != EditorInfo.IME_ACTION_NONE &&
            action != EditorInfo.IME_ACTION_UNSPECIFIED
        ) {
            connection.performEditorAction(action)
        } else {
            false
        }

        if (!handled) {
            val inputType = info?.inputType ?: 0
            val multiline = inputType and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
            if (multiline) {
                connection.commitText("\n", 1)
            } else {
                connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
            }
        }
    }

    private fun switchKeyboard() {
        val switched = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            switchToNextInputMethod(false)
        } else {
            switchToNextInputMethod(true)
        }
        if (!switched) {
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showInputMethodPicker()
        }
    }

    private fun showSettings() {
        val intent = Intent(this, SettingsActivity::class.java)
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun hasMicPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    // ---- TextSink over InputConnection ------------------------------------

    private class ImeTextSink(private val service: InputMethodService) : TextSink {
        override fun insert(text: String) {
            val connection = service.currentInputConnection ?: return
            connection.commitText(text, 1)
        }

        override fun charBeforeCursor(): Char? {
            val connection = service.currentInputConnection ?: return null
            val before = connection.getTextBeforeCursor(1, 0) ?: return null
            if (before.isEmpty()) return null
            return before[before.length - 1]
        }
    }

    private companion object {
        const val RECORDING_SCALE = 1.04f
        const val BUSY_ALPHA = 0.5f
        const val GEAR_ALPHA = 0.7f
        const val GEAR_ALPHA_DISABLED = 0.4f
        const val REPEAT_DELAY_MS = 400L
        const val REPEAT_INTERVAL_MS = 60L
    }
}
