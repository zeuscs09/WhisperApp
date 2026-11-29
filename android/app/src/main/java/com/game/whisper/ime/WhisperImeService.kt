package com.game.whisper.ime

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.text.InputType
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.content.ContextCompat
import com.game.whisper.R
import com.game.whisper.SettingsActivity
import com.game.whisper.audio.AndroidAudioRecorder
import com.game.whisper.audio.AudioRecorder
import com.game.whisper.core.DictationController
import com.game.whisper.core.DictationState
import com.game.whisper.core.SystemClock
import com.game.whisper.core.TextSink
import com.game.whisper.core.UiMessage
import com.game.whisper.settings.AppSettings
import com.game.whisper.settings.KeystoreSecretStore
import com.game.whisper.settings.SecretStore
import com.game.whisper.stt.ElevenLabsSttClient
import com.game.whisper.stt.HttpTransport
import com.game.whisper.stt.UrlConnectionTransport
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/**
 * The keyboard (spec 2.2/2.3). Inflates [R.layout.keyboard] with a hold-to-talk
 * MIC key, SPACE, BACKSPACE, ENTER and a globe key, plus a status line, and
 * delegates all dictation logic to [DictationController].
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
    private var statusLine: TextView? = null
    private var levelBar: ProgressBar? = null
    private var micButton: Button? = null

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
            stt = ElevenLabsSttClient(
                transport = transport,
                keyProvider = { secretStore.get(SecretStore.KEY_ELEVENLABS) },
                modelId = { settings.sttModelId }
            ),
            cleanup = null, // brief 2+
            textSink = imeTextSink,
            scope = scope,
            clock = SystemClock,
            language = { settings.language }
        )
        observeState()
    }

    override fun onCreateInputView(): View {
        val view = layoutInflater.inflate(R.layout.keyboard, null)
        val status = view.findViewById<TextView>(R.id.status_line)
        val bar = view.findViewById<ProgressBar>(R.id.level_bar)
        val mic = view.findViewById<Button>(R.id.key_mic)
        val space = view.findViewById<Button>(R.id.key_space)
        val backspace = view.findViewById<Button>(R.id.key_backspace)
        val enter = view.findViewById<Button>(R.id.key_enter)
        val globe = view.findViewById<Button>(R.id.key_globe)

        wireMic(mic)
        space.setOnClickListener { commitSpace() }
        backspace.setOnClickListener { deleteBackward() }
        enter.setOnClickListener { performEnter() }
        globe.setOnClickListener { switchKeyboard() }

        keyboardView = view
        statusLine = status
        levelBar = bar
        micButton = mic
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

    override fun onDestroy() {
        scope.cancel()
        recorder.stop()
        keyboardView = null
        statusLine = null
        levelBar = null
        micButton = null
        super.onDestroy()
    }

    // ---- Mic key ----------------------------------------------------------

    private fun wireMic(mic: Button) {
        mic.setOnTouchListener { view, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    if (!hasMicPermission()) {
                        controller.onMicPermissionMissing()
                        showSettings()
                    } else {
                        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        controller.onMicDown()
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    controller.onMicUp()
                    view.performClick()
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    controller.onMicUp()
                    true
                }
                else -> false
            }
        }
    }

    // ---- State rendering --------------------------------------------------

    private fun observeState() {
        scope.launch {
            controller.state.collectLatest { state -> render(state) }
        }
    }

    private fun render(state: DictationState) {
        val status = statusLine ?: return
        val bar = levelBar ?: return
        val mic = micButton ?: return

        when (state) {
            is DictationState.Idle -> {
                status.text = ""
                bar.visibility = View.INVISIBLE
                mic.isActivated = false
            }
            is DictationState.Recording -> {
                status.text = getString(R.string.status_listening)
                bar.visibility = View.VISIBLE
                bar.progress = (state.level.coerceIn(0f, 1f) * 100f).toInt()
                mic.isActivated = true
            }
            is DictationState.Transcribing -> {
                status.text = getString(R.string.status_transcribing)
                bar.visibility = View.INVISIBLE
                mic.isActivated = false
            }
            is DictationState.Cleaning -> {
                status.text = getString(R.string.status_cleaning)
                bar.visibility = View.INVISIBLE
                mic.isActivated = false
            }
            is DictationState.Inserting -> {
                status.text = ""
                bar.visibility = View.INVISIBLE
                mic.isActivated = false
            }
            is DictationState.Message -> {
                status.text = messageText(state)
                bar.visibility = View.INVISIBLE
                mic.isActivated = false
                status.setOnClickListener { handleMessageTap(state) }
            }
        }
    }

    private fun messageText(state: DictationState.Message): String = when (state.message) {
        UiMessage.MISSING_KEY -> getString(R.string.status_missing_key)
        UiMessage.KEY_REJECTED -> getString(R.string.status_key_rejected)
        UiMessage.QUOTA -> getString(R.string.status_quota)
        UiMessage.RATE_LIMITED -> getString(R.string.status_rate_limited)
        UiMessage.HTTP_ERROR -> getString(R.string.status_http_error, state.httpCode ?: 0)
        UiMessage.NETWORK -> getString(R.string.status_network)
        UiMessage.BAD_RESPONSE -> getString(R.string.status_bad_response)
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
}
