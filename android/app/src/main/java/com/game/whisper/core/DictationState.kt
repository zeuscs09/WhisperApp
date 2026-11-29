package com.game.whisper.core

/** Everything the keyboard renders, produced only by [DictationController]. */
sealed class DictationState {

    /** Nothing happening. Status line empty. */
    data object Idle : DictationState()

    /** Mic is held down; [level] is 0..1 for the level bar. */
    data class Recording(val level: Float) : DictationState()

    data object Transcribing : DictationState()

    data object Cleaning : DictationState()

    data object Inserting : DictationState()

    /**
     * A status-line message. [pendingText] is set for [UiMessage.TAP_TO_PASTE]:
     * the transcript is kept because the target field changed before it arrived.
     * [httpCode] is set for [UiMessage.HTTP_ERROR]. [providerName] is the display
     * name of the speech-to-text provider that failed (e.g. "Gemini"), for the
     * messages that are provider-specific; null when not applicable.
     */
    data class Message(
        val message: UiMessage,
        val pendingText: String? = null,
        val httpCode: Int? = null,
        val providerName: String? = null
    ) : DictationState()
}
