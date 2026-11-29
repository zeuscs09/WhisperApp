import Foundation

/// Why a speech-to-text request failed, mirroring Android's `SttFailure` and the
/// Mac app's `STTFailure`. An empty transcript from a successful request is *not*
/// a failure (see `SttResult.empty`).
public enum SttFailure: Error, Equatable, Sendable {
    /// No API key saved. Never triggers an HTTP call.
    case missingKey

    /// 401, or Gemini's 403 / 400-with-`API_KEY_INVALID`.
    case keyRejected

    /// Body mentions billing / quota / credit / payment on a non-2xx response.
    case quota

    /// 429.
    case rateLimited

    /// Any other non-2xx status.
    case http(Int)

    /// Transport failed for a reason other than a timeout.
    case network

    /// The request timed out (brief 08 on Android: a timeout is not "no internet").
    case timeout

    /// 2xx but the body could not be parsed, or had no usable text field.
    case badResponse
}
