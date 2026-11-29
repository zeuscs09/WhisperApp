import Foundation
import Security

/// Where an API key is kept. A protocol so the Keychain stays the only production
/// implementation while DEBUG builds can fall back to a file (see `DevKeyFileStore`).
protocol SecretStoring: Sendable {
    func get(_ name: String) -> String?
    @discardableResult func set(_ name: String, value: String) -> Bool
    @discardableResult func clear(_ name: String) -> Bool
}

/// The real store: one `kSecClassGenericPassword` item per provider, in the app's
/// default Keychain access group.
///
/// - `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`: never synced, never restored to
///   another device, and unreadable while the phone is locked — which is exactly when
///   a dictation cannot happen anyway.
/// - The service string keeps the items from colliding with anything else that
///   happens to use the same account names.
/// - Values are moved as `Data` and never printed, logged or put in an error.
struct KeychainSecretStore: SecretStoring {
    static let service = "com.game.whisper"

    func get(_ name: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        // No biometric prompt: a dictation must not wait for one.
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    @discardableResult
    func set(_ name: String, value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        // Update in place when the item exists; add when it does not. `SecItemUpdate`
        // accepts `kSecAttrAccessible`, so an item written by an older build is
        // brought up to `WhenUnlockedThisDeviceOnly` on the next Save.
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else { return false }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func clear(_ name: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

#if DEBUG
/// DEBUG only: reads `<WHISPER_DEV_KEYS_DIR>/stt_elevenlabs.key` and
/// `<WHISPER_DEV_KEYS_DIR>/stt_gemini.key` when the Keychain has nothing.
///
/// Used by the lead's simulator runs so no human has to type a key into the
/// Simulator's Keychain. Writes and clears still go to the Keychain, so the normal
/// Settings flow behaves exactly as in release.
struct DevKeyFileStore: SecretStoring {
    static let directoryVariable = "WHISPER_DEV_KEYS_DIR"

    let directory: String

    private func fileName(for name: String) -> String {
        // The Keychain account is e.g. "elevenlabs.apiKey"; the Mac app's key file is "stt_elevenlabs.key".
        let provider = name.split(separator: ".").first.map(String.init) ?? name
        return "stt_\(provider).key"
    }

    func get(_ name: String) -> String? {
        let path = (directory as NSString).appendingPathComponent(fileName(for: name))
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    func set(_ name: String, value: String) -> Bool { false }

    @discardableResult
    func clear(_ name: String) -> Bool { false }
}
#endif
