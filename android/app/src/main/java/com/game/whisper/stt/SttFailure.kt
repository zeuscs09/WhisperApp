package com.game.whisper.stt

/**
 * Why a speech-to-text request failed, mirroring the Mac app's `STTFailure`.
 * An empty transcript from a successful request is *not* a failure (see [SttResult.Empty]).
 */
sealed class SttFailure {

    /** No API key saved. */
    data object MissingKey : SttFailure()

    /** 401 from the service. */
    data object KeyRejected : SttFailure()

    /** Body mentions quota / credits / billing / payment (any status code). */
    data object Quota : SttFailure()

    /** 429. */
    data object RateLimited : SttFailure()

    /** Any other non-2xx status. */
    data class Http(val code: Int) : SttFailure()

    /** Read or connect timeout: the service took too long (brief 08). */
    data object Timeout : SttFailure()

    /** Any other IOException, i.e. no connectivity. */
    data object Network : SttFailure()

    /** 2xx but the JSON could not be parsed / had no usable text field. */
    data object BadResponse : SttFailure()
}
