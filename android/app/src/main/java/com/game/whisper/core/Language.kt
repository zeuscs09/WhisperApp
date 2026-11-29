package com.game.whisper.core

/**
 * The languages the speech-to-text call can ask for.
 *
 * [elevenLabsCode] is ISO 639-3 as required by ElevenLabs Scribe.
 * `null` means "omit the language_code field" and let the service auto-detect,
 * which is the default because the user mixes Thai and English.
 */
enum class Language(val elevenLabsCode: String?) {
    AUTO(null),
    THAI("tha"),
    ENGLISH("eng")
}
