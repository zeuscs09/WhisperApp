import Foundation

/// One status-line message. The core has no localisation: the app maps each case
/// to a string (spec §4), so the state machine stays testable on the Mac.
///
/// `httpError` carries the status code in `DictationState.message`'s `httpCode`.
public enum UiMessage: Equatable, Sendable {
    case missingKey
    case keyRejected
    case quota
    case rateLimited
    case httpError
    case network
    case timeout
    case badResponse
    case noMicPermission
    case micBusy
    case noSpeech
    case tapToCopy
}

/// What can be heard from outside the controller. Every assignment is reported
/// through the injected `onState` callback.
public enum DictationState: Equatable, Sendable {
    case idle
    /// The mic is open; `level` is 0…1 for the level ring.
    case recording(level: Float)
    case transcribing
    case inserting
    /// A status-line message. `provider` is the display name of the provider that
    /// failed (for provider-specific messages), `httpCode` is set for `.httpError`.
    case message(UiMessage, provider: String?, httpCode: Int?)
}
