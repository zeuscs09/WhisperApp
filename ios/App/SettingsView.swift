import SwiftUI
import WhisperCore

/// Settings, presented as a sheet from `MainView` (spec §3).
///
/// One provider at a time: the key field, its "Saved ✓" state and the model field all
/// refer to the selected provider, and switching saves the outgoing provider's model
/// first. The key itself is write-only — it is never read back into the field.
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var keyDraft = ""
    @State private var modelDraft = ""
    @State private var keyStatus: KeyStatus = .missing
    @State private var saveFailed = false
    @State private var micGranted = false

    private enum KeyStatus {
        case missing
        case saved
    }

    var body: some View {
        NavigationStack {
            Form {
                providerSection
                keySection
                modelSection
                languageSection
                keyboardSection
                microphoneSection
                aboutSection
            }
            .navigationTitle(Text("Settings", comment: "Settings screen title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        commitModelDraft()
                        dismiss()
                    } label: {
                        Text("Done", comment: "Settings screen: close the sheet")
                    }
                }
            }
            .onAppear {
                reloadForProvider()
                refreshMicStatus()
            }
            .onChange(of: model.settings.provider) { _, _ in
                reloadForProvider()
            }
        }
        .tint(Theme.primary)
    }

    // MARK: Sections

    private var providerSection: some View {
        Section {
            Picker(selection: providerBinding) {
                ForEach(SttProvider.allCases, id: \.self) { provider in
                    Text(MessageText.name(of: provider)).tag(provider)
                }
            } label: {
                Text("Provider", comment: "Settings: speech-to-text provider label")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Speech-to-text", comment: "Settings: provider section header")
        }
    }

    private var keySection: some View {
        Section {
            SecureField(
                String(localized: "API key", comment: "Settings: API key field placeholder"),
                text: $keyDraft
            )
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            HStack {
                Text(keyStatusText)
                    .font(.footnote)
                    .foregroundStyle(keyStatus == .saved ? Theme.primary : Theme.hint)
                Spacer()
                Button {
                    saveKey()
                } label: {
                    Text("Save", comment: "Settings: save the API key")
                }
                .buttonStyle(.borderless) // two buttons in one Form row: without this a tap fires both
                .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(role: .destructive) {
                    clearKey()
                } label: {
                    Text("Clear", comment: "Settings: remove the saved API key")
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(String(format: String(localized: "%@ key", comment: "Settings: API key section header, prefixed with the provider name"), MessageText.name(of: model.settings.provider)))
        } footer: {
            Text("Stored in the Keychain on this device. The key is never shown again.", comment: "Settings: API key footer")
        }
    }

    private var modelSection: some View {
        Section {
            TextField(
                model.settings.provider.defaultModel,
                text: $modelDraft
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { commitModelDraft() }
        } header: {
            Text("Model", comment: "Settings: model id section header")
        } footer: {
            Text("Leave empty to use the default.", comment: "Settings: model id footer")
        }
    }

    private var languageSection: some View {
        Section {
            Picker(selection: languageBinding) {
                ForEach(Language.allCases, id: \.self) { language in
                    Text(MessageText.name(of: language)).tag(language)
                }
            } label: {
                Text("Language", comment: "Settings: language label")
            }
        } header: {
            Text("Language", comment: "Settings: language section header")
        }
    }

    private var microphoneSection: some View {
        Section {
            LabeledContent {
                Text(micGranted
                     ? String(localized: "Allowed", comment: "Settings: microphone permission granted")
                     : String(localized: "Not allowed", comment: "Settings: microphone permission missing"))
                    .foregroundStyle(micGranted ? Theme.primary : Theme.hint)
            } label: {
                Text("Microphone", comment: "Settings: microphone permission label")
            }

            if !micGranted {
                Button {
                    model.requestMicPermissionIfNeeded { granted in
                        micGranted = granted
                    }
                } label: {
                    Text("Allow microphone", comment: "Settings: ask for microphone permission")
                }
            }
        } header: {
            Text("Microphone", comment: "Settings: microphone section header")
        }
    }

    /// Brief 11: the three setup steps on the keyboard side, and the idle timeout the
    /// owner can expect. Static text: the app cannot open the keyboard settings page
    /// deep enough to be useful (`UIApplication.openSettingsURLString` lands on the app).
    private var keyboardSection: some View {
        let minutes = Int(BridgeTiming.micIdleTimeout / 60)
        return Section {
            setupStep(1, String(localized: "Settings → General → Keyboard → Keyboards → Add New Keyboard → Whisper", comment: "Keyboard setup step 1"))
            setupStep(2, String(localized: "Tap Whisper, then turn on Allow Full Access", comment: "Keyboard setup step 2"))
            setupStep(3, String(localized: "Open Whisper once from the keyboard (it opens this app for you)", comment: "Keyboard setup step 3"))
        } header: {
            Text("Keyboard", comment: "Settings: keyboard section header")
        } footer: {
            Text(String(format: String(localized: "The microphone closes after %lld minutes without a take and reopens on the next one.", comment: "Settings: keyboard footer; the number is the idle timeout in minutes"), Int64(minutes)))
        }
    }

    private func setupStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number).")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.primary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.onKey)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent {
                Text(verbatim: appVersion)
            } label: {
                Text("Version", comment: "Settings: app version label")
            }
        } header: {
            Text("About", comment: "Settings: about section header")
        }
    }

    // MARK: Bindings

    /// Writing the provider through the settings object is what persists it; the
    /// `onChange` above then reloads the key status and the model field.
    private var providerBinding: Binding<SttProvider> {
        Binding(
            get: { model.settings.provider },
            set: { newValue in
                guard newValue != model.settings.provider else { return }
                // Persist the outgoing provider's model before the switch, then let the
                // `onChange` handler reload the key status and the model field.
                commitModelDraft()
                model.settings.provider = newValue
            }
        )
    }

    private var languageBinding: Binding<Language> {
        Binding(
            get: { model.settings.language },
            set: { model.settings.language = $0 }
        )
    }

    // MARK: Actions

    private func reloadForProvider() {
        keyDraft = ""
        saveFailed = false
        modelDraft = model.settings.storedModel(for: model.settings.provider)
        reloadKeyStatus()
    }

    private func reloadKeyStatus() {
        // Only whether a key exists is read; the value never comes back into the UI.
        let name = model.settings.provider.secretName
        let present = model.hasKey(for: name)
        keyStatus = present ? .saved : .missing
    }

    private func saveKey() {
        let value = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

        // The Keychain can refuse (locked device, entitlements): never crash on Save,
        // keep the typed text so the owner can retry.
        let saved = model.saveKey(value, for: model.settings.provider)
        saveFailed = !saved
        if saved {
            keyDraft = ""
            reloadKeyStatus()
        }
    }

    private func clearKey() {
        model.removeKey(for: model.settings.provider)
        keyDraft = ""
        saveFailed = false
        reloadKeyStatus()
    }

    private func commitModelDraft() {
        model.settings.setModel(modelDraft, for: model.settings.provider)
        modelDraft = model.settings.storedModel(for: model.settings.provider)
    }

    private func refreshMicStatus() {
        model.requestMicPermissionIfNeeded { granted in
            micGranted = granted
        }
    }

    // MARK: Copy

    private var keyStatusText: String {
        if saveFailed {
            return String(localized: "Could not save the key", comment: "Settings: the Keychain refused the key")
                + " (\(KeychainSecretStore.lastFailureStatus))"
        }
        return keyStatus == .saved
            ? String(localized: "Saved ✓", comment: "Settings: an API key is stored for this provider")
            : String(localized: "No key saved", comment: "Settings: no API key stored for this provider")
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        if short.isEmpty { return build }
        if build.isEmpty { return short }
        return "\(short) (\(build))"
    }
}
