package com.game.whisper.stt

import com.game.whisper.core.Language

/** Outcome of one transcription attempt. */
sealed class SttResult {

    /** Recognised, non-empty, already trimmed text. */
    data class Text(val value: String) : SttResult()

    /** The service answered 2xx but heard nothing. Not an error. */
    data object Empty : SttResult()

    /** Something went wrong; [failure] maps to a status-line message. */
    data class Failure(val failure: SttFailure) : SttResult()
}

/** Uploads WAV audio and returns a transcript. */
interface SttClient {
    suspend fun transcribe(wav: ByteArray, language: Language): SttResult
}
