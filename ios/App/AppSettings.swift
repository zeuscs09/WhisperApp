import Foundation
import WhisperCore

/// User-visible preferences, in `UserDefaults`.
///
/// The API keys are *not* here: they live in the Keychain (`KeychainSecretStore`) and
/// only the selected provider's name and model ids are stored in defaults.
///
/// `@Observable` so a SwiftUI view that reads `provider` / `language` re-renders when
/// they change (provider rows in Settings, the hint under the mic).
///
/// **Not** `@MainActor`: the core reads `language` / `provider` / the model through
/// plain closures, and a `@MainActor` class would make those closures themselves main
/// actor-isolated, which the core's `@Sendable` signatures (and the Swift 5 language
/// mode's checks) do not allow. `UserDefaults` is thread-safe, and the app only ever
/// touches an instance from the main actor (the UI).
@Observable
final class AppSettings {
    private enum Key {
        static let provider = "whisper.provider"
        static let language = "whisper.language"
        static let model = "whisper.model."
        static let hasCopied = "whisper.hasCopiedOnce"
    }

    private let defaults: UserDefaults

    var provider: SttProvider {
        didSet { defaults.set(provider.rawValue, forKey: Key.provider) }
    }

    var language: Language {
        didSet { defaults.set(language.rawValue, forKey: Key.language) }
    }

    /// Set once the first result has been copied, so the mic hint can mention the
    /// clipboard only where it is true.
    private(set) var hasCopiedOnce: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedProvider = defaults.string(forKey: Key.provider)
        self.provider = storedProvider.flatMap(SttProvider.init(rawValue:)) ?? .defaultProvider

        let storedLanguage = defaults.string(forKey: Key.language)
        self.language = storedLanguage.flatMap(Language.init(rawValue:)) ?? .auto

        self.hasCopiedOnce = defaults.bool(forKey: Key.hasCopied)
    }

    /// The model id to send. An empty setting means "use the provider's default".
    func model(for provider: SttProvider) -> String {
        let stored = defaults.string(forKey: Key.model + provider.rawValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? provider.defaultModel : stored
    }

    /// What the Settings field shows: the stored value, or empty when the default is
    /// in use (the placeholder then shows `provider.defaultModel`).
    func storedModel(for provider: SttProvider) -> String {
        defaults.string(forKey: Key.model + provider.rawValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func setModel(_ value: String, for provider: SttProvider) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == provider.defaultModel {
            defaults.removeObject(forKey: Key.model + provider.rawValue)
        } else {
            defaults.set(trimmed, forKey: Key.model + provider.rawValue)
        }
    }

    func markCopiedOnce() {
        if !hasCopiedOnce {
            hasCopiedOnce = true
            defaults.set(true, forKey: Key.hasCopied)
        }
    }
}
