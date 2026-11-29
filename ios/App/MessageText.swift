import Foundation
import WhisperCore

/// Localisation of everything the core reports. The core is deliberately free of
/// user-facing text (spec §4): this is the only place that turns a `UiMessage` into
/// a sentence the owner reads.
///
/// All strings come from `Localizable.xcstrings` (English source, Thai translations),
/// so the literals below must match that catalog's keys exactly — `%@` is the
/// provider's display name, `%lld` the HTTP status code.
enum MessageText {
    /// The status row for a state, or `nil` when the row shows the waveform or the
    /// spinner instead (the view picks between the three).
    static func text(for state: DictationState) -> String? {
        switch state {
        case .idle, .recording, .transcribing, .inserting:
            return nil
        case let .message(message, provider, httpCode):
            return text(for: message, provider: provider, httpCode: httpCode)
        }
    }

    /// The provider-specific sentences are built from the name the core attached to
    /// the message (never from the current settings), so a failure always names the
    /// provider that actually failed.
    ///
    /// The `%@` placeholders are filled with `String(format:)` on purpose: it takes a
    /// plain Swift `String`, so this compiles on every toolchain, and a translation can
    /// reorder the placeholders — the Thai word order lives in the catalog, not here.
    static func text(for message: UiMessage, provider: String?, httpCode: Int?) -> String {
        let name = provider ?? ""

        switch message {
        case .missingKey:
            // Every provider has its own key, so a missing key has to say which one.
            return String(format: String(localized: "%@: no API key saved", comment: "Status line: no API key saved for this provider"), name)
        case .keyRejected:
            return String(format: String(localized: "%@: key rejected", comment: "Status line: the provider refused the API key"), name)
        case .quota:
            // Gemini reports quota problems through billing wording (brief 05), which
            // needs a different sentence from ElevenLabs' "out of credits".
            if provider == SttProvider.gemini.displayName {
                return String(format: String(localized: "%@: billing or quota problem", comment: "Status line: Gemini billing / quota wording"), name)
            }
            return String(format: String(localized: "%@: out of credits", comment: "Status line: the provider is out of credits"), name)
        case .rateLimited:
            return String(format: String(localized: "%@: too many requests", comment: "Status line: rate limited"), name)
        case .httpError:
            return String(format: String(localized: "%@: error %lld", comment: "Status line: unexpected HTTP status; the number is the status code"), name, Int64(httpCode ?? 0))
        case .network:
            return String(localized: "No internet connection", comment: "Status line: the request never reached the provider")
        case .timeout:
            return String(format: String(localized: "%@: took too long, try again", comment: "Status line: the provider timed out"), name)
        case .badResponse:
            return String(format: String(localized: "%@: unexpected response", comment: "Status line: the provider answered with something unreadable"), name)
        case .noMicPermission:
            return String(localized: "Allow microphone access in Settings", comment: "Status line: microphone permission is denied")
        case .micBusy:
            return String(localized: "Microphone is busy", comment: "Status line: another app is using the microphone")
        case .noSpeech:
            return String(localized: "No speech heard", comment: "Status line: the transcript came back empty")
        case .tapToCopy:
            // v1 always has a clipboard target, so the core never produces this; the
            // string exists so the catalog stays complete and the switch exhaustive.
            return String(localized: "Result copied", comment: "Status line: the transcript is on the clipboard")
        }
    }

    /// True when tapping the message should open Settings (a missing or rejected key).
    static func opensSettings(_ message: UiMessage) -> Bool {
        switch message {
        case .missingKey, .keyRejected:
            return true
        case .quota, .rateLimited, .httpError, .network, .timeout, .badResponse,
             .noMicPermission, .micBusy, .noSpeech, .tapToCopy:
            return false
        }
    }

    // MARK: Settings labels

    static func name(of provider: SttProvider) -> String {
        switch provider {
        case .elevenLabs:
            return String(localized: "ElevenLabs", comment: "Speech-to-text provider name")
        case .gemini:
            return String(localized: "Gemini", comment: "Speech-to-text provider name")
        }
    }

    static func name(of language: Language) -> String {
        switch language {
        case .auto:
            return String(localized: "Auto (Thai + English)", comment: "Language setting: detect the language of each take")
        case .thai:
            return String(localized: "ไทย", comment: "Language setting: Thai only")
        case .english:
            return String(localized: "English", comment: "Language setting: English only")
        }
    }
}
