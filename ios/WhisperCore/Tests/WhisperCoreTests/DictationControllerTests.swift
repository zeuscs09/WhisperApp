import XCTest
@testable import WhisperCore

// MARK: - Fakes

@MainActor
final class FakeRecorder: AudioRecording {
    var canStart = true
    var samples: [Int16] = Array(repeating: 100, count: 1_600)
    var level: Float = 0
    var elapsed: TimeInterval = 0
    var maxDuration: TimeInterval = 120

    private(set) var startCalls = 0
    private(set) var stopCalls = 0

    func start() -> Bool {
        startCalls += 1
        return canStart
    }

    func stop() -> [Int16] {
        stopCalls += 1
        return samples
    }
}

@MainActor
final class FakeClipboard: ClipboardSink {
    private(set) var copied: [String] = []

    func copy(_ text: String) {
        copied.append(text)
    }
}

/// One canned result per call; falls back to the last queued one.
final class FakeSttClient: SttClient, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [SttResult]
    private var recorded: [(wav: Data, language: Language)] = []

    init(result: SttResult = .text("hello")) {
        self.results = [result]
    }

    init(results: [SttResult]) {
        self.results = results
    }

    var calls: [(wav: Data, language: Language)] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func transcribe(wav: Data, language: Language) async -> SttResult {
        lock.lock()
        recorded.append((wav, language))
        let result = results.first ?? .text("hello")
        if results.count > 1 { results.removeFirst() }
        lock.unlock()
        return result
    }
}

/// Virtual time. `sleep` records the requested duration and suspends on a
/// continuation that only the test resumes, so "still showing at 3.9 s, idle at
/// 4.0 s" is exercised without touching the wall clock.
///
/// A class, not a struct: the controller's `sleep` closure must observe the same
/// instance the test inspects (a struct member would be captured by value).
@MainActor
final class FakeSleeper {
    private struct Waiter {
        let duration: TimeInterval
        let continuation: CheckedContinuation<Void, Never>
    }

    private var waiters: [Waiter] = []
    private(set) var requestedDurations: [TimeInterval] = []

    var pendingCount: Int { waiters.count }

    /// Performs the wait, then runs `resume` on the main actor. Cancellation is the
    /// controller's business; this only models the passing of time.
    nonisolated func sleep(_ duration: TimeInterval, resume: @escaping @MainActor () -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Task { @MainActor in
                self.requestedDurations.append(duration)
                self.waiters.append(Waiter(duration: duration, continuation: continuation))
            }
        }
        await MainActor.run { resume() }
    }

    /// The equivalent of "the timer fired".
    func releaseAll() {
        let current = waiters
        waiters.removeAll()
        for waiter in current {
            waiter.continuation.resume()
        }
    }
}

// MARK: - Tests

@MainActor
final class DictationControllerTests: XCTestCase {
    private var sleeper = FakeSleeper()
    private var clockNow: TimeInterval = 0
    private var states: [DictationState] = []
    private var currentProvider: SttProvider = .defaultProvider
    private var currentLanguage: Language = .auto
    private var providerReads: [SttProvider] = []

    override func setUp() async throws {
        try await super.setUp()
        sleeper = FakeSleeper()
        clockNow = 0
        states = []
        currentProvider = .defaultProvider
        currentLanguage = .auto
        providerReads = []
    }

    private func makeController(
        recorder: FakeRecorder? = nil,
        clipboard: FakeClipboard? = nil,
        client: @escaping @MainActor (SttProvider) -> SttClient = { _ in FakeSttClient() }
    ) -> DictationController {
        makeController(
            recorder: recorder ?? FakeRecorder(),
            clipboard: clipboard ?? FakeClipboard(),
            client: client
        )
    }

    private func makeController(
        recorder: FakeRecorder,
        clipboard: FakeClipboard,
        client: @escaping @MainActor (SttProvider) -> SttClient
    ) -> DictationController {
        let sleeper = self.sleeper
        return DictationController(
            recorder: recorder,
            stt: { provider in client(provider) },
            clipboard: clipboard,
            clock: { [unowned self] in self.clockNow },
            sleep: { duration in
                // The controller's `sleep` must hand the wake-up back to the actor;
                // the fake models only the passage of time.
                await sleeper.sleep(duration, resume: {})
            },
            language: { [unowned self] in self.currentLanguage },
            provider: { [unowned self] in
                self.providerReads.append(self.currentProvider)
                return self.currentProvider
            },
            onState: { [unowned self] in self.states.append($0) }
        )
    }

    /// Lets queued main-actor work (the level task, the transcription task) run.
    /// A single `Task.yield()` can be satisfied by the calling task itself, so yield
    /// several times: one hop per suspended task.
    /// Lets queued main-actor work run. `Task.yield()` only returns control to the
    /// scheduler, so a chain of suspended tasks needs a few turns: the level task, the
    /// transcription task, and the message-timer task each need their own.
    private func settle(_ hops: Int = 8) async {
        for _ in 0..<hops {
            await Task.yield()
        }
    }

    /// Press, hold past the 0.3 s minimum, release, let the work run.
    private func dictate(_ controller: DictationController, hold: TimeInterval = 1.0) async {
        controller.start()
        clockNow += hold
        controller.stop()
        await settle()
    }

    // MARK: Happy path

    func testHappyPathReportsTheFullStateSequence() async throws {
        let recorder = FakeRecorder()
        let clipboard = FakeClipboard()
        let client = FakeSttClient(result: .text("  สวัสดีครับ  "))
        let controller = makeController(recorder: recorder, clipboard: clipboard, client: { _ in client })

        currentLanguage = .thai
        controller.start()
        XCTAssertEqual(controller.state, .recording(level: 0))

        clockNow += 1.0
        controller.stop()
        await settle()

        XCTAssertEqual(states, [
            .recording(level: 0),
            .transcribing,
            .inserting,
            .idle,
        ])
        XCTAssertEqual(clipboard.copied, ["สวัสดีครับ"])
        XCTAssertEqual(client.calls.count, 1)
        XCTAssertEqual(client.calls.first?.language, .thai)
        XCTAssertEqual(client.calls.first?.wav.prefix(4), Data("RIFF".utf8))
        XCTAssertEqual(recorder.stopCalls, 1)

        // Nothing was shown as a message, so no timer was armed.
        XCTAssertTrue(sleeper.requestedDurations.isEmpty)
        await controller.waitUntilIdle()
        XCTAssertEqual(controller.state, .idle)
    }

    func testProviderIsReadWhenRecordingStarts() async {
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(client: { _ in client })

        var clientProviders: [SttProvider] = []
        let recording = makeController(client: { provider in
            clientProviders.append(provider)
            return client
        })

        currentProvider = .gemini
        recording.start()
        // Switching mid-take must not change who transcribes this take.
        currentProvider = .elevenLabs
        clockNow += 1.0
        recording.stop()
        await settle()

        XCTAssertEqual(providerReads, [.gemini])
        XCTAssertEqual(clientProviders, [.gemini])
    }

    func testASecondStartWhileRecordingIsIgnored() async {
        let recorder = FakeRecorder()
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(recorder: recorder, client: { _ in client })

        controller.start()
        // Same call, no suspension point in between: the guard must already hold.
        controller.start()
        XCTAssertEqual(recorder.startCalls, 1)

        clockNow += 1.0
        controller.stop()
        await settle()
        XCTAssertEqual(client.calls.count, 1)
    }

    // MARK: 0.3 s rule

    func testAShortTakeIsDiscardedWithoutCallingStt() async {
        let recorder = FakeRecorder()
        let clipboard = FakeClipboard()
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(recorder: recorder, clipboard: clipboard, client: { _ in client })

        controller.start()
        clockNow += 0.29
        controller.stop()
        await settle()

        XCTAssertEqual(recorder.stopCalls, 1)
        XCTAssertEqual(client.calls.count, 0)
        XCTAssertTrue(clipboard.copied.isEmpty)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(states, [.recording(level: 0), .idle])
    }

    func testATakeOfExactlyThreeHundredMillisecondsIsTranscribed() async {
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(client: { _ in client })

        await dictate(controller, hold: 0.3)
        XCTAssertEqual(client.calls.count, 1)
    }

    func testAnEmptyRecordingIsDiscarded() async {
        let recorder = FakeRecorder()
        recorder.samples = []
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(recorder: recorder, client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(client.calls.count, 0)
        XCTAssertEqual(controller.state, .idle)
    }

    // MARK: Recorder refuses

    func testRecorderRefusingToStartShowsMicBusyThenIdle() async {
        let recorder = FakeRecorder()
        recorder.canStart = false
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(recorder: recorder, client: { _ in client })

        controller.start()
        XCTAssertEqual(controller.state, .message(.micBusy, provider: nil, httpCode: nil))
        // The timer task starts on the next scheduler turn, so don't look at it yet.
        await settle()
        XCTAssertEqual(sleeper.requestedDurations, [DictationController.messageDuration])
        XCTAssertEqual(sleeper.pendingCount, 1)

        sleeper.releaseAll()
        await settle(2)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(client.calls.count, 0)
    }

    // MARK: 120 s cap

    func testReachingTheCapStopsAndTranscribesByItself() async {
        let recorder = FakeRecorder()
        let client = FakeSttClient(result: .text("long take"))
        let clipboard = FakeClipboard()
        let controller = makeController(recorder: recorder, clipboard: clipboard, client: { _ in client })

        controller.start()
        // The recorder reports a full take; the level task notices on its next tick.
        recorder.elapsed = recorder.maxDuration
        await settle()

        XCTAssertEqual(recorder.stopCalls, 1)
        XCTAssertEqual(client.calls.count, 1)
        XCTAssertEqual(clipboard.copied, ["long take"])
        XCTAssertEqual(controller.state, .idle)

        // The user lets go afterwards: nothing else happens.
        controller.stop()
        await settle()
        XCTAssertEqual(recorder.stopCalls, 1)
        XCTAssertEqual(client.calls.count, 1)
    }

    func testTheCapIgnoresTheMinimumDurationRule() async {
        let recorder = FakeRecorder()
        let client = FakeSttClient(result: .text("hi"))
        let controller = makeController(recorder: recorder, client: { _ in client })

        controller.start()
        // A clock that never moves: only the cap can trigger the transcription.
        recorder.elapsed = recorder.maxDuration
        await settle()

        XCTAssertEqual(client.calls.count, 1)
    }

    // MARK: Failure messages

    func testTimeoutFailureNamesTheProviderAndClearsAfterFourSeconds() async {
        let client = FakeSttClient(result: .failure(.timeout))
        let controller = makeController(client: { _ in client })

        currentProvider = .gemini
        await dictate(controller)

        let shown = DictationState.message(.timeout, provider: "Gemini", httpCode: nil)
        XCTAssertEqual(controller.state, shown)
        XCTAssertEqual(sleeper.requestedDurations, [DictationController.messageDuration])
        XCTAssertEqual(sleeper.pendingCount, 1)

        // The timer has not fired yet: the message is still on screen.
        XCTAssertEqual(controller.state, shown)

        sleeper.releaseAll()
        await settle(2)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(states, [.recording(level: 0), .transcribing, shown, .idle])
        XCTAssertEqual(client.calls.count, 1)
    }

    func testHTTPFailureCarriesTheStatusCode() async {
        let client = FakeSttClient(result: .failure(.http(503)))
        let controller = makeController(client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(controller.state, .message(.httpError, provider: "ElevenLabs", httpCode: 503))
        sleeper.releaseAll()
        await settle(2)
        XCTAssertEqual(controller.state, .idle)
    }

    func testNetworkFailureDoesNotNameTheProvider() async {
        let client = FakeSttClient(result: .failure(.network))
        let controller = makeController(client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(controller.state, .message(.network, provider: nil, httpCode: nil))
    }

    func testNoSpeechShowsAShortMessageAndClearsAfterOneAndAHalfSeconds() async {
        let client = FakeSttClient(result: .empty)
        let controller = makeController(client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(controller.state, .message(.noSpeech, provider: nil, httpCode: nil))
        XCTAssertEqual(sleeper.requestedDurations, [DictationController.shortMessageDuration])

        sleeper.releaseAll()
        await settle(2)
        XCTAssertEqual(controller.state, .idle)
    }

    func testAWhitespaceOnlyTranscriptCountsAsNoSpeech() async {
        let client = FakeSttClient(result: .text("   "))
        let clipboard = FakeClipboard()
        let controller = makeController(clipboard: clipboard, client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(controller.state, .message(.noSpeech, provider: nil, httpCode: nil))
        XCTAssertTrue(clipboard.copied.isEmpty)
    }

    func testStartingAgainWhileAMessageShowsCancelsItsTimer() async {
        let client = FakeSttClient(results: [.failure(.network), .text("hi")])
        let clipboard = FakeClipboard()
        let controller = makeController(clipboard: clipboard, client: { _ in client })

        await dictate(controller)
        XCTAssertEqual(controller.state, .message(.network, provider: nil, httpCode: nil))
        XCTAssertEqual(sleeper.pendingCount, 1)

        controller.start()
        XCTAssertEqual(controller.state, .recording(level: 0))

        // The old 4 s timer firing must not knock the new take back to idle.
        sleeper.releaseAll()
        await settle(2)
        XCTAssertEqual(controller.state, .recording(level: 0))

        clockNow += 1.0
        controller.stop()
        await settle()
        XCTAssertEqual(clipboard.copied, ["hi"])
        XCTAssertEqual(controller.state, .idle)
    }
}
