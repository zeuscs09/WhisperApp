package com.game.whisper

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView
import androidx.core.content.ContextCompat
import com.game.whisper.core.Language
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
    private lateinit var modelField: EditText
    private lateinit var languageSpinner: Spinner
    private lateinit var keyboardStatus: TextView
    private lateinit var micPermissionButton: Button
    private lateinit var cleanupSwitch: Switch

    private val languages = listOf(Language.AUTO, Language.THAI, Language.ENGLISH)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_settings)

        settings = AppSettings(this)
        secretStore = KeystoreSecretStore(this)

        apiKeyField = findViewById(R.id.field_api_key)
        apiKeyStatus = findViewById(R.id.api_key_status)
        modelField = findViewById(R.id.field_model_id)
        languageSpinner = findViewById(R.id.spinner_language)
        keyboardStatus = findViewById(R.id.keyboard_status)
        micPermissionButton = findViewById(R.id.button_mic_permission)
        cleanupSwitch = findViewById(R.id.switch_cleanup)

        setupLanguageSpinner()
        setupApiKey()
        setupModelId()
        setupButtons()
        setupCleanupPlaceholder()
    }

    override fun onResume() {
        super.onResume()
        refreshMicPermission()
        refreshKeyboardStatus()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_MIC) {
            refreshMicPermission()
        }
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
                    secretStore.put(SecretStore.KEY_ELEVENLABS, value)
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
            secretStore.clear(SecretStore.KEY_ELEVENLABS)
            apiKeyField.setText("")
            refreshApiKeyStatus()
        }
    }

    private fun setupModelId() {
        modelField.setText(settings.sttModelId)
        modelField.setOnFocusChangeListener { _, hasFocus ->
            if (!hasFocus) {
                settings.sttModelId = modelField.text.toString()
                modelField.setText(settings.sttModelId)
            }
        }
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
        val present = !secretStore.get(SecretStore.KEY_ELEVENLABS).isNullOrBlank()
        apiKeyStatus.text = getString(
            if (present) R.string.settings_api_key_saved else R.string.settings_api_key_missing
        )
    }

    private fun refreshMicPermission() {
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        micPermissionButton.text = getString(
            if (granted) R.string.settings_mic_granted else R.string.settings_allow_mic
        )
        micPermissionButton.isEnabled = !granted
    }

    private fun refreshKeyboardStatus() {
        val enabled = Imes.isWhisperEnabled(this)
        keyboardStatus.text = getString(
            if (enabled) R.string.settings_keyboard_enabled else R.string.settings_keyboard_disabled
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
