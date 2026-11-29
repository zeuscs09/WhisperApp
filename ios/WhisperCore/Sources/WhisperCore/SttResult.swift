import Foundation

/// The outcome of one transcription request.
public enum SttResult: Equatable, Sendable {
    case text(String)
    case empty
    case failure(SttFailure)
}

/// One speech-to-text backend. Implementations never store the API key and never
/// put it into a URL, a body, an error value or a log line.
public protocol SttClient: Sendable {
    func transcribe(wav: Data, language: Language) async -> SttResult
}
