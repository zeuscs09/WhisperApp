package com.game.whisper.core

/**
 * Optional AI polish of the raw transcript (brief 2+). Implementations must
 * never throw for network reasons; returning null means "use the raw text".
 * The controller also treats a thrown exception as null.
 */
interface CleanupClient {
    suspend fun clean(text: String, language: Language): String?
}
