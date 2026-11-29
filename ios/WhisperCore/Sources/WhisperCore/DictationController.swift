import Foundation

/// The dictation state machine (spec 2.3), a port of Android's `DictationController`.
///
/// Rules:
/// - `start()` opens the recorder and reads the provider **now**; a second `start()`
///   while recording or transcribing is ignored.
/// - `stop()` before 0.3 s is discarded without calling STT.
/// - When the take reaches the recorder's `maxDuration` the controller stops and
///   transcribes by itself, without the 0.3 s rule; a later `stop()` does nothing.
/// - Failures show a message for 4 s (1.5 s for "no speech") and return to `idle`.
///   The wait uses the injected `sleep`, so tests use virtual time.
/// - A transcript is handed to the `ClipboardSink` (no cursor, no leading space).
@MainActor
public final class DictationController {
    /// A take shorter than this is discarded (spec 2.3).
    public static let minimumDuration: TimeInterval = 0.3
    /// How long a failure message stays on screen.
    public static let messageDuration: TimeInterval = 4.0
    /// How long "no speech heard" stays on screen.
    public static let shortMessageDuration: TimeInterval = 1.5

    private let recorder: AudioRecording
    private let stt: @MainActor (SttProvider) -> SttClient
    private let clipboard: ClipboardSink
    private let clock: @MainActor () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let language: @MainActor () -> Language
    private let provider: @MainActor () -> SttProvider
    private let onState: @MainActor (DictationState) -> Void

    private var recordingStartedAt: TimeInterval = 0
    private var recordingProvider: SttProvider = SttProvider.defaultProvider
    private var workTask: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    /// Bumped whenever a pending message timer is superseded, so an in-flight timer
    /// that resumes late cannot clear a newer state.
    private var messageGeneration = 0

    /// The state most recently reported through `onState`.
    public private(set) var state: DictationState = .idle

    public init(
        recorder: AudioRecording,
        stt: @escaping @MainActor (SttProvider) -> SttClient,
        clipboard: ClipboardSink,
        clock: @escaping @MainActor () -> TimeInterval,
        sleep: @escaping @Sendable (TimeInterval) async -> Void,
        language: @escaping @MainActor () -> Language = { .auto },
        provider: @escaping @MainActor () -> SttProvider = { SttProvider.defaultProvider },
        onState: @escaping @MainActor (DictationState) -> Void
    ) {
        self.recorder = recorder
        self.stt = stt
        self.clipboard = clipboard
        self.clock = clock
        self.sleep = sleep
        self.language = language
        self.provider = provider
        self.onState = onState
    }

    // MARK: - Public API

    /// Starts recording. Ignored while already busy.
    public func start() {
        // A second tap while the microphone is open (or a take is being transcribed)
        // is ignored: the state machine owns the busy rule, not the UI.
        switch state {
        case .recording, .transcribing, .inserting:
            return
        case .idle, .message:
            break
        }

        cancelMessage()

        guard recorder.start() else {
            showMessage(.micBusy)
            return
        }

        recordingStartedAt = clock()
        recordingProvider = provider()
        setState(.recording(level: 0))

        levelTask?.cancel()
        levelTask = Task { @MainActor [weak self] in
            // Let `start()` return and the caller observe `.recording` before the
            // first level refresh.
            await Task.yield()
            while true {
                guard let self, !Task.isCancelled else { return }
                guard case .recording = self.state else { return }

                let level = min(max(self.recorder.level, 0), 1)
                self.setState(.recording(level: level))

                if self.recorder.elapsed >= self.recorder.maxDuration {
                    // Cap reached: stop and transcribe right away, even though the
                    // user may still be holding the button. The 0.3 s rule does not
                    // apply to a take this long.
                    self.finishRecording(applyMinimumDuration: false)
                    return
                }

                // Do not spin: wait out the poll interval. Cancellation (stop, or a
                // new start) lands here, so a cancelled loop simply exits.
                try? await Task.sleep(nanoseconds: Self.levelPollNanoseconds)
                if Task.isCancelled { return }
            }
        }
    }

    /// Stops recording and transcribes, unless the take was too short.
    public func stop() {
        guard case .recording = state else { return }
        cancelLevelTask()
        finishRecording(applyMinimumDuration: true)
    }

    /// Waits for all in-flight work (transcription, message timers) to finish.
    /// The app does not need this; tests do, and it is harmless in production.
    public func waitUntilIdle() async {
        while let task = (workTask ?? messageTask) {
            await task.value
            if workTask == task { workTask = nil }
            if messageTask == task { messageTask = nil }
        }
    }

    // MARK: - Internals

    private func finishRecording(applyMinimumDuration: Bool) {
        cancelLevelTask()
        let elapsed = clock() - recordingStartedAt
        let samples = recorder.stop()
        let usedProvider = recordingProvider

        let tooShort = applyMinimumDuration && elapsed < Self.minimumDuration
        if tooShort || samples.isEmpty {
            setState(.idle)
            return
        }

        startWork(samples: samples, provider: usedProvider)
    }

    private func startWork(samples: [Int16], provider: SttProvider) {
        workTask?.cancel()
        setState(.transcribing)

        let wav = WavEncoder.encode(pcm: samples)
        let currentLanguage = language()
        let client = stt(provider)

        workTask = Task { @MainActor [weak self] in
            let result = await client.transcribe(wav: wav, language: currentLanguage)
            guard let self, !Task.isCancelled else { return }

            switch result {
            case .failure(let failure):
                self.showFailure(failure, provider: provider)
            case .empty:
                self.showMessage(.noSpeech, short: true)
            case .text(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    self.showMessage(.noSpeech, short: true)
                } else {
                    self.finishWork(trimmed)
                }
            }
        }
    }

    private func finishWork(_ text: String) {
        setState(.inserting)
        clipboard.copy(text)
        setState(.idle)
        workTask = nil
    }

    private func showFailure(_ failure: SttFailure, provider usedProvider: SttProvider) {
        // Every provider-specific message names the provider; `network` is the one
        // that does not ("no internet" reads the same for both).
        let name = usedProvider.displayName
        switch failure {
        case .missingKey: showMessage(.missingKey, provider: name)
        case .keyRejected: showMessage(.keyRejected, provider: name)
        case .quota: showMessage(.quota, provider: name)
        case .rateLimited: showMessage(.rateLimited, provider: name)
        case .network: showMessage(.network)
        case .timeout: showMessage(.timeout, provider: name)
        case .badResponse: showMessage(.badResponse, provider: name)
        case .http(let code): showMessage(.httpError, provider: name, httpCode: code)
        }
    }

    private func showMessage(
        _ message: UiMessage,
        provider name: String? = nil,
        httpCode: Int? = nil,
        short: Bool = false
    ) {
        setState(.message(message, provider: name, httpCode: httpCode))
        // `workTask` (transcription) is done at this point; only the timer remains.
        workTask = nil
        scheduleClear(after: short ? Self.shortMessageDuration : Self.messageDuration)
    }

    private func scheduleClear(after duration: TimeInterval) {
        cancelMessage()
        messageGeneration += 1
        let generation = messageGeneration
        let sleep = self.sleep
        messageTask = Task { @MainActor [weak self] in
            // `Task.isCancelled` is not reliable here (the awaited work may resume on
            // a different task), so the generation number is what decides.
            await sleep(duration)
            guard let self, self.messageGeneration == generation else { return }
            self.setState(.idle)
            self.messageTask = nil
        }
    }

    private func setState(_ newState: DictationState) {
        state = newState
        onState(newState)
    }

    private func cancelLevelTask() {
        levelTask?.cancel()
        levelTask = nil
    }

    private func cancelMessage() {
        messageTask?.cancel()
        messageTask = nil
        messageGeneration += 1
    }

    /// How often the level ring is refreshed while recording.
    private static let levelPollNanoseconds: UInt64 = 60_000_000
}
