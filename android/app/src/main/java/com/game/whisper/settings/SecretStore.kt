package com.game.whisper.settings

/**
 * Encrypted storage for API keys. [name] is a stable identifier such as
 * [KEY_ELEVENLABS]; the value is never logged.
 */
interface SecretStore {

    /** Returns the stored secret, or null when absent or undecryptable. */
    fun get(name: String): String?

    /** Stores (or replaces) [value] under [name]. */
    fun put(name: String, value: String)

    /** Removes the secret under [name]. */
    fun clear(name: String)

    companion object {
        const val KEY_ELEVENLABS: String = "elevenlabs_key"
        const val KEY_GEMINI: String = "gemini_key"
        const val KEY_CLEANUP: String = "cleanup_key"
    }
}
