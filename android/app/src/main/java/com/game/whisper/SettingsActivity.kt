package com.game.whisper

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.RadioButton
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.game.whisper.core.Language
import com.game.whisper.core.SttProvider
import com.game.whisper.ime.Imes
import com.game.whisper.settings.AppSettings
import com.game.whisper.settings.KeystoreSecretStore
import com.game.whisper.settings.SecretStore

/**
 * Launcher screen (spec 2.6). Because an IME cannot request runtime permissions
 * itself, the user grants the microphone here, then enables and picks the
 * Whisper keyboard from the system settings opened by the buttons.
 *
 * The AI clean-up fields are shown disabled with a "coming soon" note (brief 2+).
 */
class SettingsActivity : Activity() {

    private lateinit var settings: AppSettings
    private lateinit var secretStore: SecretStore

    private lateinit var apiKeyField: EditText
    private lateinit var apiKeyStatus: TextView
    private lateinit var sttModelField: EditText
    private lateinit var radioElevenLabs: RadioButton
    private lateinit var radioGemini: RadioButton
    private lateinit var languageSpinner: Spinner
    private lateinit var micStepStatus: TextView
    private lateinit var keyboardStepStatus: TextView
    private lateinit var apiStepStatus: TextView
    private lateinit var micPermissionButton: Button
    private lateinit var cleanupSwitch: Switch

    private val languages = listOf(Language.AUTO, Language.THAI, Language.ENGLISH)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_settings)
        applyWindowInsets()

        settings = AppSettings(this)
        secretStore = KeystoreSecretStore(this)

        apiKeyField = findViewById(R.id.field_api_key)
        apiKeyStatus = findViewById(R.id.api_key_status)
        sttModelField = findViewById(R.id.field_stt_model)
        radioElevenLabs = findViewById(R.id.radio_elevenlabs)
        radioGemini = findViewById(R.id.radio_gemini)
        languageSpinner = findViewById(R.id.spinner_language)
        micStepStatus = findViewById(R.id.mic_step_status)
        keyboardStepStatus = findViewById(R.id.keyboard_step_status)
        apiStepStatus = findViewById(R.id.api_step_status)
        micPermissionButton = findViewById(R.id.button_mic_permission)
        cleanupSwitch = findViewById(R.id.switch_cleanup)

        setupLanguageSpinner()
        setupApiKey()
        setupProvider()
        setupButtons()
        setupCleanupPlaceholder()
    }

    override fun onResume() {
        super.onResume()
        refreshSteps()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_MIC) {
            refreshSteps()
        }
    }

    /**
     * Edge-to-edge on targetSdk 35: content draws under the status bar by default.
     * Pad the root ScrollView by the system bars, cutout and IME insets instead of
     * hard-coding a top margin.
     */
    private fun applyWindowInsets() {
        val root = findViewById<View>(R.id.settings_root)
        val basePaddingTop = root.paddingTop
        val basePaddingBottom = root.paddingBottom
        val basePaddingStart = root.paddingStart
        val basePaddingEnd = root.paddingEnd

        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or
                    WindowInsetsCompat.Type.displayCutout() or
                    WindowInsetsCompat.Type.ime()
            )
            view.setPadding(
                basePaddingStart + bars.left,
                basePaddingTop + bars.top,
                basePaddingEnd + bars.right,
                basePaddingBottom + bars.bottom
            )
            insets
        }
        ViewCompat.requestApplyInsets(root)
    }

    // ---- Setup ------------------------------------------------------------

    private fun setupLanguageSpinner() {
        val labels = languages.map { labelFor(it) }
        val adapter = ArrayAdapter(this, android.R.layout.simple_spinner_item, labels)
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        languageSpinner.adapter = adapter
        languageSpinner.setSelection(languages.indexOf(settings.language).coerceAtLeast(0))
        languageSpinner.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onItemSelected(
                parent: android.widget.AdapterView<*>?,
                view: android.view.View?,
                position: Int,
                id: Long
            ) {
                val selected = languages.getOrNull(position) ?: return
                settings.language = selected
            }

            override fun onNothingSelected(parent: android.widget.AdapterView<*>?) = Unit
        }
    }

    private fun setupApiKey() {
        refreshApiKeyStatus()
        findViewById<Button>(R.id.button_save_key).setOnClickListener {
            val value = apiKeyField.text.toString().trim()
            if (value.isNotEmpty()) {
                // Keystore can fail on some devices (KeyStoreException,
                // GeneralSecurityException, ProviderException). Never crash on Save,
                // and keep the typed text so the user can retry (spec 2.5).
                val saved = try {
                    secretStore.put(keyName(settings.sttProvider), value)
                    true
                } catch (e: Exception) {
                    false
                }
                if (saved) {
                    apiKeyField.setText("")
                    refreshApiKeyStatus()
                } else {
                    apiKeyStatus.text = getString(R.string.settings_key_save_failed)
                }
            }
        }
        findViewById<Button>(R.id.button_clear_key).setOnClickListener {
            secretStore.clear(keyName(settings.sttProvider))
            apiKeyField.setText("")
            refreshApiKeyStatus()
        }
    }

    /**
     * Provider selection (brief 05). One set of key + model fields is reused: on a
     * provider change the model field is reloaded from that provider's own setting
     * and the key status refers to that provider's key.
     */
    private fun setupProvider() {
        radioElevenLabs.isChecked = settings.sttProvider == SttProvider.ELEVENLABS
        radioGemini.isChecked = settings.sttProvider == SttProvider.GEMINI

        radioElevenLabs.setOnClickListener { selectProvider(SttProvider.ELEVENLABS) }
        radioGemini.setOnClickListener { selectProvider(SttProvider.GEMINI) }

        sttModelField.setOnFocusChangeListener { _, hasFocus ->
            if (!hasFocus) {
                settings.setSttModelId(settings.sttProvider, sttModelField.text.toString())
                reloadModelField()
            }
        }
        reloadModelField()
    }

    private fun selectProvider(provider: SttProvider) {
        if (settings.sttProvider == provider) return
        // Persist any pending edit for the outgoing provider before switching.
        val pending = sttModelField.text.toString().trim()
        if (pending.isNotEmpty()) {
            settings.setSttModelId(settings.sttProvider, pending)
        }
        settings.sttProvider = provider
        apiKeyField.setText("")
        reloadModelField()
        refreshApiKeyStatus()
    }

    private fun reloadModelField() {
        sttModelField.setText(settings.sttModelId(settings.sttProvider))
    }

    /** SecretStore name of the currently selected provider's key. */
    private fun keyName(provider: SttProvider): String = when (provider) {
        SttProvider.ELEVENLABS -> SecretStore.KEY_ELEVENLABS
        SttProvider.GEMINI -> SecretStore.KEY_GEMINI
    }

    private fun setupButtons() {
        micPermissionButton.setOnClickListener { requestMicPermission() }
        findViewById<Button>(R.id.button_enable_keyboard).setOnClickListener {
            startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
        }
        findViewById<Button>(R.id.button_choose_keyboard).setOnClickListener {
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showInputMethodPicker()
        }
    }

    private fun setupCleanupPlaceholder() {
        cleanupSwitch.isChecked = settings.cleanupEnabled
        cleanupSwitch.isEnabled = false
        findViewById<EditText>(R.id.field_cleanup_endpoint).setText(settings.cleanupEndpoint)
        findViewById<EditText>(R.id.field_cleanup_model).setText(settings.cleanupModel)
        findViewById<EditText>(R.id.field_cleanup_key).setText("")
    }

    // ---- State ------------------------------------------------------------

    private fun refreshApiKeyStatus() {
        val present = !secretStore.get(keyName(settings.sttProvider)).isNullOrBlank()
        apiKeyStatus.text = getString(
            if (present) R.string.settings_api_key_saved else R.string.settings_api_key_missing
        )
        apiStepStatus.text = getString(
            if (present) R.string.step_status_done else R.string.step_status_pending
        )
        apiStepStatus.setTextColor(
            ContextCompat.getColor(this, if (present) R.color.primary else R.color.hint_text)
        )
    }

    /** Refreshes the three numbered setup marks; called from onResume and after a grant. */
    private fun refreshSteps() {
        refreshMicPermission()
        refreshKeyboardStatus()
        refreshApiKeyStatus()
    }

    private fun refreshMicPermission() {
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        micStepStatus.text = getString(
            if (granted) R.string.step_status_done else R.string.step_status_pending
        )
        micStepStatus.setTextColor(
            ContextCompat.getColor(this, if (granted) R.color.primary else R.color.hint_text)
        )
        micPermissionButton.text = getString(
            if (granted) R.string.settings_mic_granted else R.string.settings_allow_mic
        )
        micPermissionButton.isEnabled = !granted
    }

    private fun refreshKeyboardStatus() {
        val enabled = Imes.isWhisperEnabled(this)
        keyboardStepStatus.text = getString(
            if (enabled) R.string.step_status_done else R.string.step_status_pending
        )
        keyboardStepStatus.setTextColor(
            ContextCompat.getColor(this, if (enabled) R.color.primary else R.color.hint_text)
        )
    }

    private fun requestMicPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MIC)
        }
    }

    private fun labelFor(language: Language): String = when (language) {
        Language.AUTO -> getString(R.string.settings_language_auto)
        Language.THAI -> getString(R.string.settings_language_thai)
        Language.ENGLISH -> getString(R.string.settings_language_english)
    }

    private companion object {
        private const val REQUEST_MIC = 1001
    }
}
