import AVFoundation
import Foundation
import WhisperCore

/// The `@Observable` object the views read: the dictation state, the last result, the
/// settings and the secret store.
///
/// It owns the `DictationController` and is the only place the core's dependencies are
/// wired together. Everything here is `@MainActor`, like the core.
@MainActor
@Observable
final class AppModel {
    /// What the status row shows. Mirrors the controller's state via `onState`.
    private(set) var state: DictationState = .idle
    /// The last transcript, kept so the result card survives the pasteboard.
    private(set) var lastResult: String?
    /// True while the microphone is open.
    @ObservationIgnored private(set) var isRecording = false
    /// True when permission was refused and the banner should offer Settings.
    @ObservationIgnored private(set) var micPermissionDenied = false

    let settings: AppSettings

    /// The keyboard flow (brief 11): warm mic, loopback bridge, keyboard-driven takes.
    @ObservationIgnored let keyboard: KeyboardHost
    /// The screen shown after the keyboard opened the mic (`whisper://record`).
    /// Published so `WhisperApp` can show the calm "ready" view instead of the mic.
    var keyboardReadyScreen: Bool = false

    @ObservationIgnored private let secrets: SecretStoring
    @ObservationIgnored private let recorder: AudioRecording
    @ObservationIgnored private let controller: DictationController
    @ObservationIgnored private let sink: PasteboardSink
    @ObservationIgnored private let bridge: KeyboardBridge

    /// `-fake-recorder <path>` in DEBUG builds swaps in a WAV file (see `FakeWavRecorder`).
    init(
        settings: AppSettings? = nil,
        secrets: SecretStoring? = nil,
        recorder: AudioRecording? = nil
    ) {
        let settings = settings ?? AppSettings()
        self.settings = settings
        self.secrets = secrets ?? Self.makeSecretStore()

        // The sink needs `self` to publish `lastResult`; the controller needs the
        // sink; so the sink is created with a closure that hops back onto the model.
        var copiedHandler: ((String) -> Void)?
        var stateHandler: (@MainActor (DictationState) -> Void)?
        let sink = PasteboardSink(onCopied: { text in copiedHandler?(text) })
        self.sink = sink

        let recorder: AudioRecording = recorder ?? Self.makeAudioRecorder()
        self.recorder = recorder

        let secrets = self.secrets
        self.controller = DictationController(
            recorder: recorder,
            stt: { provider in Self.makeClient(provider: provider, secrets: secrets, settings: settings) },
            clipboard: sink,
            clock: { ProcessInfo.processInfo.systemUptime },
            sleep: { seconds in
                // `Task.sleep` takes nanoseconds; keep the multiplication in Double and
                // guard against a negative or absurd duration instead of trusting it.
                let clamped = min(max(seconds, 0), 3_600)
                try? await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
            },
            language: { settings.language },
            provider: { settings.provider },
            onState: { newState in stateHandler?(newState) }
        )

        let bridge = KeyboardBridge()
        self.bridge = bridge
        self.keyboard = KeyboardHost(
            bridge: bridge,
            settings: settings,
            secrets: self.secrets,
            messageText: { message, provider, httpCode in
                MessageText.text(for: message, provider: provider, httpCode: httpCode)
            }
        )
        // `keyboard` is a `let` assigned above; nothing else captures it before this.
        // The bridge lives as long as the app; its 5 min mic timeout belongs to the host.
        bridge.start()

        stateHandler = { [weak self] newState in
            guard let self else { return }
            self.state = newState
            self.isRecording = Self.isRecording(newState)
        }

        copiedHandler = { [weak self] text in
            self?.lastResult = text
            self?.settings.markCopiedOnce()
        }
    }

    // MARK: Actions

    /// One tap starts, the next stops (spec §3). Permission is checked first: without
    /// it the recorder would only fail, and the owner would see "microphone is busy".
    func toggleRecording() {
        if isRecording {
            controller.stop()
            return
        }

        switch state {
        case .recording, .transcribing, .inserting:
            return
        case .idle, .message:
            break
        }

        // Only the permission prompt is asynchronous; `start()` itself is immediate and
        // has no callback, so it runs inside the completion once permission is settled.
        requestMicPermissionIfNeeded { [weak self] granted in
            guard let self else { return }
            guard granted else {
                // The banner and its "Open Settings" button are the whole UI here;
                // calling the controller would only add a message on top of them.
                return
            }
            // A take from the main screen owns the microphone: the keyboard's warm
            // engine must let go of the input first (brief 11), and a transcript it
            // was still holding is no longer wanted.
            self.keyboard.suspend()
            self.bridge.clearResult()
            self.controller.start()
        }
    }

    /// Asks for the microphone once, then answers on the main actor.
    ///
    /// `AVAudioApplication.requestRecordPermission` calls its block on an arbitrary
    /// thread (the header says so), so the result is hopped back to the main actor.
    func requestMicPermissionIfNeeded(completion: @escaping @MainActor (Bool) -> Void) {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            micPermissionDenied = false
            completion(true)
        case .denied:
            micPermissionDenied = true
            completion(false)
        case .undetermined:
            AVAudioApplication.requestRecordPermission { granted in
                Task { @MainActor in
                    self.micPermissionDenied = !granted
                    completion(granted)
                }
            }
        @unknown default:
            micPermissionDenied = true
            completion(false)
        }
    }

    /// Re-reads permission, e.g. when the app comes back from Settings.
    func refreshMicPermission() {
        micPermissionDenied = AVAudioApplication.shared.recordPermission == .denied
    }

    func clearResult() {
        lastResult = nil
    }

    // MARK: Keyboard URL (brief 11)

    /// `whisper://record` — the keyboard bounced here: open the mic so the first tap is
    /// instant, ask for the microphone if needed, and show the calm "ready" screen.
    /// Rebinds the keyboard bridge if the system cancelled it (see `KeyboardBridge`).
    func restartBridgeIfNeeded() {
        bridge.restartIfNeeded()
    }

    func handleKeyboardURL(_ url: URL) {
        guard url.scheme == KeyboardURL.scheme else { return }
        bridge.restartIfNeeded()
        switch KeyboardURL.action(of: url) {
        case .record:
            requestMicPermissionIfNeeded { [weak self] granted in
                guard let self else { return }
                guard granted else {
                    // The banner on the main screen offers Settings; no calm screen.
                    self.keyboardReadyScreen = false
                    return
                }
                self.keyboard.openMic()
                self.keyboardReadyScreen = true
            }
        case .stop:
            keyboard.closeMic()
            keyboardReadyScreen = false
        case .unknown:
            break
        }
    }

    /// Leaves the calm screen (the owner tapped "Back to the app" or swiped it away).
    /// The mic stays warm: that is what makes the next keyboard tap instant.
    func dismissKeyboardReadyScreen() {
        keyboardReadyScreen = false
    }


    // MARK: API keys

    /// Whether a key is stored for this secret name. The value itself is never exposed:
    /// Settings only needs to know that one exists.
    func hasKey(for name: String) -> Bool {
        guard let value = secrets.get(name) else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Saves the key and reports whether it stuck. The Keychain can refuse (locked
    /// device, entitlements), so the caller keeps the typed text on `false`.
    func saveKey(_ value: String, for provider: SttProvider) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return secrets.set(provider.secretName, value: trimmed)
    }

    func removeKey(for provider: SttProvider) {
        secrets.clear(provider.secretName)
    }

    func copyLastResult() {
        guard let text = lastResult, !text.isEmpty else { return }
        sink.copy(text)
    }

    /// True while a take is being transcribed (the status row shows a spinner).
    var isTranscribing: Bool {
        switch state {
        case .transcribing, .inserting:
            return true
        default:
            return false
        }
    }

    /// The display name of the provider that will transcribe the next take.
    var providerName: String {
        MessageText.name(of: settings.provider)
    }

    /// The live level while recording, 0 otherwise.
    var recordingLevel: Float {
        switch state {
        case let .recording(level):
            return min(max(level, 0), 1)
        default:
            return 0
        }
    }

    /// True when the recorder has not been opened, i.e. `start()` is allowed.
    var canStartRecording: Bool {
        switch state {
        case .recording, .transcribing, .inserting:
            return false
        case .idle, .message:
            return true
        }
    }

    // MARK: Wiring

    private static func isRecording(_ state: DictationState) -> Bool {
        if case .recording = state { return true }
        return false
    }

    /// A client is built per dictation (Android brief 05): the provider's key and model
    /// are read then, so a change in Settings applies to the next take.
    ///
    /// `nonisolated` because the core stores the client factory as a plain closure; the
    /// captured references (`SecretStoring`, `AppSettings`) are safe to read from any
    /// isolation domain, and every value read here is an immutable settings lookup.
    nonisolated private static func makeClient(
        provider: SttProvider,
        secrets: SecretStoring,
        settings: AppSettings
    ) -> SttClient {
        let transport = URLSessionTransport()
        switch provider {
        case .elevenLabs:
            return ElevenLabsSttClient(
                transport: transport,
                key: { secrets.get(provider.secretName) },
                model: { settings.model(for: provider) }
            )
        case .gemini:
            return GeminiSttClient(
                transport: transport,
                key: { secrets.get(provider.secretName) },
                model: { settings.model(for: provider) }
            )
        }
    }

    /// Runs inside `init` on the main actor (both recorders are `@MainActor` types).
    private static func makeAudioRecorder() -> any AudioRecording {
        #if DEBUG
        if let fake = FakeWavRecorder.fromLaunchArguments() {
            return fake
        }
        #endif
        return AudioEngineRecorder()
    }

    nonisolated private static func makeSecretStore() -> SecretStoring {
        let keychain = KeychainSecretStore()
        #if DEBUG
        // `WHISPER_DEV_KEYS_DIR` lets a simulator run use a key file instead of typing
        // one into the Keychain. Keychain values always win, and release builds have
        // no such fallback.
        if let directory = ProcessInfo.processInfo.environment[DevKeyFileStore.directoryVariable],
           !directory.isEmpty {
            return CompositeSecretStore(primary: keychain, fallback: DevKeyFileStore(directory: directory))
        }
        #endif
        return keychain
    }
}

/// Tries `primary` (the Keychain) first and falls back to `fallback` (a dev key file)
/// only when the primary has nothing for that name.
struct CompositeSecretStore: SecretStoring {
    let primary: SecretStoring
    let fallback: SecretStoring

    func get(_ name: String) -> String? {
        if let value = primary.get(name), !value.isEmpty {
            return value
        }
        return fallback.get(name)
    }

    @discardableResult
    func set(_ name: String, value: String) -> Bool {
        primary.set(name, value: value)
    }

    @discardableResult
    func clear(_ name: String) -> Bool {
        primary.clear(name)
    }
}
