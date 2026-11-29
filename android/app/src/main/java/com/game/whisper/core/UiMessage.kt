package com.game.whisper.core

/**
 * One status-line message the IME shows. Each value maps to a string resource in
 * the IME, so the controller stays free of Android types.
 *
 * For [HTTP_ERROR] the status code rides along in
 * [DictationState.Message.httpCode]; it is null for every other value.
 */
enum class UiMessage {
    MISSING_KEY,
    KEY_REJECTED,
    QUOTA,
    RATE_LIMITED,
    HTTP_ERROR,
    NETWORK,
    TIMEOUT,
    BAD_RESPONSE,
    NO_MIC_PERMISSION,
    MIC_BUSY,
    NO_SPEECH,
    TAP_TO_PASTE,
    LISTENING,
    TRANSCRIBING,
    CLEANING
}
