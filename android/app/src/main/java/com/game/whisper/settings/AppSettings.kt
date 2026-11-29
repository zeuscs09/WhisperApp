package com.game.whisper.settings

import android.content.Context
import android.content.SharedPreferences
import com.game.whisper.core.Language

/**
 * Non-secret preferences in plain SharedPreferences (spec 2.2 `Settings`):
 * language, clean-up flag, model ids and clean-up endpoint. Keys live here so
 * both [com.game.whisper.ime.WhisperImeService] and
 * [com.game.whisper.SettingsActivity] share one source of truth.
 */
class AppSettings(context: Context) {

    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    var language: Language
        get() {
            val stored = prefs.getString(KEY_LANGUAGE, null) ?: return Language.AUTO
            return runCatching { Language.valueOf(stored) }.getOrDefault(Language.AUTO)
        }
        set(value) = prefs.edit().putString(KEY_LANGUAGE, value.name).apply()

    var cleanupEnabled: Boolean
        get() = prefs.getBoolean(KEY_CLEANUP_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_CLEANUP_ENABLED, value).apply()

    var sttModelId: String
        get() = prefs.getString(KEY_STT_MODEL, null).orEmpty().ifBlank { DEFAULT_STT_MODEL }
        set(value) = prefs.edit().putString(KEY_STT_MODEL, value.trim()).apply()

    var cleanupEndpoint: String
        get() = prefs.getString(KEY_CLEANUP_ENDPOINT, null).orEmpty().ifBlank { DEFAULT_CLEANUP_ENDPOINT }
        set(value) = prefs.edit().putString(KEY_CLEANUP_ENDPOINT, value.trim()).apply()

    var cleanupModel: String
        get() = prefs.getString(KEY_CLEANUP_MODEL, null).orEmpty().ifBlank { DEFAULT_CLEANUP_MODEL }
        set(value) = prefs.edit().putString(KEY_CLEANUP_MODEL, value.trim()).apply()

    companion object {
        private const val PREFS_NAME = "whisper_settings"

        private const val KEY_LANGUAGE = "language"
        private const val KEY_CLEANUP_ENABLED = "cleanup_enabled"
        private const val KEY_STT_MODEL = "stt_model"
        private const val KEY_CLEANUP_ENDPOINT = "cleanup_endpoint"
        private const val KEY_CLEANUP_MODEL = "cleanup_model"

        const val DEFAULT_STT_MODEL = "scribe_v1"
        const val DEFAULT_CLEANUP_ENDPOINT = "https://api.groq.com/openai/v1/chat/completions"
        const val DEFAULT_CLEANUP_MODEL = "llama-3.3-70b-versatile"
    }
}
