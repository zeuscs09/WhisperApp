import Foundation
import WhisperCore

/// The app side of the keyboard flow (brief 11): a mic that stays warm, a
/// `DictationController` driven by the keyboard's requests, and the state the bridge
/// serves.
///
/// `DictationController` is reused unchanged. The keyboard flow adds three things on
/// top:
/// - **Warm mic.** `WarmRecorder` keeps the engine running between takes, so `/start`
///   is instant. After `BridgeTiming.micIdleTimeout` (5 min) with no take the mic is
///   closed and reopened on the next `/start`.
/// - **Continuation.** The keyboard calls `/stop`, hears `transcribing`, and then
///   *polls* — it is not in the app's teas, so it cannot be told. `/start` while
///   transcribing is therefore recorded: the moment the transcript lands, the
///   controller starts a new take, exactly as if the owner had tapped again on the main
///   screen (the core ignores the tap otherwise). If the transcript is an error or
///   "no speech", the pending start is dropped instead.
/// - **Result memory.** A finished transcript goes to `StoredTextSink`, never to the
///   pasteboard, and `KeyboardBridge` serves it until the keyboard acks it.
///
/// Everything here is `@MainActor`, like the core and the app's other controllers.
/// Lets the controller's closures reach the host before `init` has finished (a closure
/// cannot capture `self` while a stored property is still unassigned).
@MainActor
private final class WeakHostBox {
    weak var host: KeyboardHost?
}

@MainActor
final class KeyboardHost {
    /// What the bridge publishes (minus the result and heartbeat, which it fills itself).
    private(set) var lastMessage: String?
    private var messageShownAt: TimeInterval?

    private let recorder: WarmRecorder
    private let controller: DictationController
    private let bridge: KeyboardBridge
    /// Localisation for error messages: the keyboard shows them verbatim, so the app
    /// is the only place a `UiMessage` becomes a sentence.
    private let messageText: (UiMessage, String?, Int?) -> String

    private var isActive = false
    private var idleDeadline: TimeInterval = 0
    private var idleTimer: Timer?
    /// `/start` arrived while transcribing: continue when the transcript lands.
    private var wantsContinuation = false
    /// Set when `/stop` was called with no take to stop (the app was not recording):
    /// the transcript of a take just started by a late start must not be kept.
    private var discardNextTranscript = false

    init(
        bridge: KeyboardBridge,
        settings: AppSettings,
        secrets: SecretStoring,
        messageText: @escaping (UiMessage, String?, Int?) -> String
    ) {
        let recorder = WarmRecorder()
        self.recorder = recorder
        self.bridge = bridge
        self.messageText = messageText

        // The sink runs on the main actor inside the controller's `finishWork`, i.e.
        // *after* `init` has returned; `self` is captured weakly so the controller does
        // not keep the host alive through its sink. `true` means the text was kept.
        let box = WeakHostBox()
        let sink = StoredTextSink { text in
            guard let self = box.host else { return false }
            guard !self.discardNextTranscript else {
                self.discardNextTranscript = false
                return false
            }
            self.bridge.publish(text)
            return true
        }

        self.controller = DictationController(
            recorder: recorder,
            stt: { provider in Self.makeClient(provider: provider, secrets: secrets, settings: settings) },
            clipboard: sink,
            clock: { ProcessInfo.processInfo.systemUptime },
            sleep: { seconds in
                let clamped = min(max(seconds, 0), 3_600)
                try? await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
            },
            language: { settings.language },
            provider: { settings.provider },
            onState: { state in
                box.host?.didChange(to: state)
            }
        )
        box.host = self

        bridge.snapshot = { [weak self] in
            self?.snapshot() ?? BridgeState(heartbeat: Date().timeIntervalSince1970, phase: .idle)
        }
        bridge.onAction = { [weak self] action in
            self?.handle(action)
        }
        bridge.onAck = { [weak self] _ in
            self?.touchIdleDeadline()
        }
        bridge.onRequest = { [weak self] in
            self?.checkIdle()
        }

        // A timer for the life of the host. iOS throttles timers in the background, so
        // the timer alone cannot promise "5 minutes": every keyboard request also runs
        // `checkIdle` (see `bridge.onRequest`), so the mic closes on the first poll
        // after the deadline even if the timer never fired.
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.checkIdle()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.idleTimer = timer
    }

    // MARK: Public surface (used by `AppModel` and the keyboard URL)

    /// A take is open or the mic is warm.
    var isBusy: Bool {
        switch controller.state {
        case .recording, .transcribing, .inserting: return true
        case .idle, .message: return false
        }
    }

    /// The microphone is open (the keyboard's "ready" indicator).
    var isMicOpen: Bool { recorder.isMicOpen }

    /// Why the mic could not be opened (for the calm screen); `nil` when it is open.
    var micOpenError: String? { recorder.lastOpenError }

    /// Opens the mic without starting a take: what `whisper://record` does, so the
    /// first keyboard tap is instant. Permission is assumed granted by the caller (the
    /// calm screen in `KeyboardHostView` owns the request).
    @discardableResult
    func openMic() -> Bool {
        isActive = true
        let opened = recorder.openMic()
        if opened {
            touchIdleDeadline()
        }
        return opened
    }

    /// Closes the mic (`whisper://stop`, the 5 min idle timeout, or the owner dictating
    /// from the main screen). `stop()` is safe in every non-recording state: it is the
    /// core's own guard, and without it the engine could swap formats while a
    /// transcription is reading samples out of the old one.
    func closeMic() {
        _ = controller.stop()
        bridge.clearResult()
        recorder.closeMic()
        wantsContinuation = false
        discardNextTranscript = false
        isActive = false
    }

    /// `AppModel` calls this before the main screen starts its own take: the warm engine
    /// must not hold the input while `AudioEngineRecorder` is recording. Unconditional:
    /// a take in flight must end before the session is reconfigured, even if the mic
    /// flag says otherwise.
    func suspend() {
        closeMic()
    }

    /// True while the warm path (rather than the main screen) owns the microphone.
    var isActiveForKeyboard: Bool { isActive }

    // MARK: Actions

    private func handle(_ action: BridgeHTTP.Action) {
        switch action {
        case .start:
            startTake()
        case .stop:
            stopTake()
        case .cancel:
            _ = controller.stop()
            clearTranscript()
            discardNextTranscript = false
        case .state, .ack, .notFound, .badRequest:
            break
        }
    }

    private func startTake() {
        touchIdleDeadline()

        if case .transcribing = controller.state {
            // Tap during "Transcribing…": continue with a new take once it lands.
            wantsContinuation = true
            return
        }

        discardNextTranscript = false
        wantsContinuation = false
        isActive = true
        bridge.clearResult()
        controller.start()
    }

    private func stopTake() {
        touchIdleDeadline()
        guard case .recording = controller.state else {
            // No take to stop (the keyboard asked twice, or arrived late). A take that
            // starts right after this one must not be typed later out of context.
            discardNextTranscript = true
            return
        }
        controller.stop()
    }

    /// Drops the served transcript and does not continue a pending take — this is the
    /// keyboard's ×. (`discardNextTranscript` is turned on by `stopTake` when it finds
    /// nothing to stop; that covers a take that starts a moment later.)
    private func clearTranscript() {
        wantsContinuation = false
        bridge.clearResult()
    }

    // MARK: State → bridge

    private func didChange(to state: DictationState) {
        touchIdleDeadline()

        switch state {
        case let .message(message, provider, httpCode):
            lastMessage = messageText(message, provider, httpCode)
            messageShownAt = Date().timeIntervalSince1970
            wantsContinuation = false

        case .idle:
            // A new take asked for during "Transcribing…" starts now, exactly as a
            // second tap on the main screen would.
            if wantsContinuation {
                wantsContinuation = false
                discardNextTranscript = false
                isActive = true
                bridge.clearResult()
                controller.start()
            }

        case .recording, .transcribing, .inserting:
            lastMessage = nil
            messageShownAt = nil
        }
    }

    /// The state the bridge serves right now: no result (the bridge adds it), no
    /// heartbeat (the bridge adds it).
    private func snapshot() -> BridgeState {
        var phase: BridgeState.Phase = .idle
        var level: Float = 0
        var seconds: TimeInterval = 0

        switch controller.state {
        case .idle, .inserting, .message:
            phase = .idle
        case let .recording(currentLevel):
            phase = .recording
            level = currentLevel
            seconds = recorder.elapsed
        case .transcribing:
            phase = .transcribing
        }

        // The handler only shows the served message while idle + fresh, so the app
        // reports the message with its own deadline in mind, then forgets it.
        var message: String?
        if phase == .idle, let lastMessage, let shownAt = messageShownAt,
           Date().timeIntervalSince1970 - shownAt <= BridgeTiming.messageLifetime {
            message = lastMessage
        }

        return BridgeState(
            heartbeat: Date().timeIntervalSince1970,
            phase: phase,
            level: level,
            seconds: seconds,
            result: nil,
            message: message,
            micOpenFor: recorder.micOpenFor
        )
    }

    // MARK: Idle timeout

    /// Re-arms the "no take for 5 minutes → close the mic" clock. Ends of takes re-arm
    /// it like any other event.
    private func touchIdleDeadline() {
        idleDeadline = Date().timeIntervalSince1970 + BridgeTiming.micIdleTimeout
    }

    /// Runs every 10 s while `KeyboardHost` lives.
    private func checkIdle() {
        guard isActive else { return }
        guard Date().timeIntervalSince1970 >= idleDeadline else { return }

        switch controller.state {
        case .idle, .message:
            // Nothing in flight: release the microphone and let the session go.
            closeMic()
        case .recording, .transcribing, .inserting:
            // Mid-take (or waiting for the transcript): give it another window.
            touchIdleDeadline()
        }
    }

    // MARK: Wiring (same clients as the main screen)

    /// A client is built per dictation, with the provider's key and model read then —
    /// identical to `AppModel`. `nonisolated` for the same reason as there: the core
    /// stores the factory as a plain closure.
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
}
