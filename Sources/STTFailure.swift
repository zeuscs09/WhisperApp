import Foundation

/// Why a cloud STT request failed. An empty transcript from a successful request is not a failure.
enum STTFailure: Error, Equatable {
    case missingKey
    case invalidEndpoint
    case unreadableAudio
    case keyRejected
    case billing
    case rateLimited
    case network
    case http(Int)

    /// Returns nil for 2xx responses.
    static func fromHTTP(statusCode: Int, data: Data) -> STTFailure? {
        guard !(200..<300).contains(statusCode) else { return nil }

        let body = String(decoding: data, as: UTF8.self).lowercased()
        if body.contains("billing") { return .billing }

        switch statusCode {
        case 401, 403: return .keyRejected
        case 429: return .rateLimited
        default: return .http(statusCode)
        }
    }

    /// Short enough for the one-line StatusPill.
    func message(provider: String) -> String {
        let reason: String
        switch self {
        case .missingKey: reason = "no API key"
        case .invalidEndpoint: reason = "bad endpoint"
        case .unreadableAudio: reason = "no audio file"
        case .keyRejected: reason = "key rejected"
        case .billing: reason = "billing issue"
        case .rateLimited: reason = "rate limited"
        case .network: reason = "network error"
        case .http(let code): reason = "error \(code)"
        }
        return "\(provider): \(reason)"
    }
}
