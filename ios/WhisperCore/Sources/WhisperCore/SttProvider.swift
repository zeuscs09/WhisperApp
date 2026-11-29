import Foundation

/// Which speech-to-text service a dictation uses (brief 05). Each provider keeps
/// its own API key and model id; `displayName` is what the status line prefixes to
/// failures — never a key.
public enum SttProvider: String, CaseIterable, Sendable {
    case elevenLabs
    case gemini

    public var displayName: String {
        switch self {
        case .elevenLabs: return "ElevenLabs"
        case .gemini: return "Gemini"
        }
    }

    public var defaultModel: String {
        switch self {
        case .elevenLabs: return "scribe_v2"
        case .gemini: return "gemini-3.5-flash"
        }
    }

    /// Keychain account name for this provider's API key. Stable: changing it
    /// would strand keys already stored on the device.
    public var secretName: String {
        switch self {
        case .elevenLabs: return "elevenlabs.apiKey"
        case .gemini: return "gemini.apiKey"
        }
    }

    public static let defaultProvider: SttProvider = .elevenLabs
}
