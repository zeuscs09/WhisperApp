package com.game.whisper.core

/**
 * Which speech-to-text service a dictation uses. Each provider keeps its own API
 * key and model id; [displayName] is what the status line prefixes to failures
 * (never a key).
 */
enum class SttProvider(
    val storageKey: String,
    val displayName: String,
    val defaultModel: String
) {
    ELEVENLABS(
        storageKey = "elevenlabs",
        displayName = "ElevenLabs",
        defaultModel = "scribe_v1"
    ),
    GEMINI(
        storageKey = "gemini",
        displayName = "Gemini",
        defaultModel = "gemini-3.5-flash"
    );

    companion object {
        val DEFAULT: SttProvider = ELEVENLABS

        /** Resolves a stored name, falling back to [DEFAULT] for anything unknown. */
        fun fromStorageKey(key: String?): SttProvider =
            entries.firstOrNull { it.storageKey == key } ?: DEFAULT
    }
}
