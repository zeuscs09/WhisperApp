import Foundation

/// The languages a speech-to-text call can ask for.
///
/// `elevenLabsCode` is ISO 639-3 as required by ElevenLabs Scribe.
/// `nil` means "omit the `language_code` field" and let the service auto-detect,
/// which is the default because the owner mixes Thai and English (spec 2.4).
public enum Language: String, CaseIterable, Sendable {
    case auto
    case thai
    case english

    public var elevenLabsCode: String? {
        switch self {
        case .auto: return nil
        case .thai: return "tha"
        case .english: return "eng"
        }
    }
}
