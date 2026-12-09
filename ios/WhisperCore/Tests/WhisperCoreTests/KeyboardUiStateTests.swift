import XCTest
@testable import WhisperCore

/// Brief 11: the keyboard's whole state machine and the JSON that feeds it.
///
/// No wall-clock sleeps anywhere: `now` is a number this file owns, and the reducer
/// reads nothing else. Every `XCTAssert…` names the production line it protects (the
/// `NOTES.md` mutation table points back here).
final class KeyboardUiStateTests: XCTestCase {
    /// One second after the Unix epoch is fine: only differences matter.
    private let now: TimeInterval = 1_000

    // MARK: Helpers

    /// A state whose heartbeat is `age` seconds before `now` (0 = the app beat just now).
    private func replyingAt(_ now: TimeInterval, age: TimeInterval = 0, phase: BridgeState.Phase = .idle) -> BridgeState {
        BridgeState(heartbeat: now - age, phase: phase)
    }

    private func freshState(
        phase: BridgeState.Phase = .idle,
        level: Float = 0,
        seconds: TimeInterval = 0,
        result: BridgeResult? = nil,
        message: String? = nil,
        micOpenFor: TimeInterval = 0
    ) -> BridgeState {
        // heartbeat == now: as fresh as it gets.
        BridgeState(
            heartbeat: now,
            phase: phase,
            level: level,
            seconds: seconds,
            result: result,
            message: message,
            micOpenFor: micOpenFor
        )
    }

    private func inputs(
        _ state: BridgeState?,
        access: Bool = true,
        now at: TimeInterval? = nil,
        display: KeyboardDisplay = KeyboardDisplay()
    ) -> KeyboardInputs {
        KeyboardInputs(state: state, hasFullAccess: access, now: at ?? now, display: display)
    }

    private func ui(_ state: BridgeState?, access: Bool = true, display: KeyboardDisplay = KeyboardDisplay()) -> KeyboardUiState {
        KeyboardReducer.uiState(inputs: inputs(state, access: access, display: display))
    }

    // MARK: - Every state

    func testANoAnswerMeansIdle() {
        // Catches: `guard let state = inputs.state else { return .idle }` (a missing
        // answer must never surface as "transcribing" or a crash).
        XCTAssertEqual(ui(nil), .idle)
    }

    func testNoFullAccessBeatsEverythingElse() {
        // Catches: the `guard inputs.hasFullAccess` line, and its position: even a warm
        // app that is mid-recording shows "no access" to a keyboard that may not use the
        // network (without Full Access there is no way to reach /state at all).
        let busy = freshState(phase: .recording, level: 0.5, seconds: 3, result: BridgeResult(id: "r1", text: "hi"))
        XCTAssertEqual(ui(busy, access: false), .noAccess)
        XCTAssertEqual(ui(nil, access: false), .noAccess)
    }

    func testAWarmIdleAppMeansIdle() {
        XCTAssertEqual(ui(freshState()), .idle)
    }

    func testRecordingCarriesSecondsAndLevel() {
        // Catches: the `.recording` branch (seconds/level) and the clamp.
        XCTAssertEqual(
            ui(freshState(phase: .recording, level: 0.42, seconds: 7.5)),
            .recording(seconds: 7.5, level: 0.42)
        )
        // Out-of-range values from the wire are clamped, never shown as-is.
        XCTAssertEqual(
            ui(freshState(phase: .recording, level: 3, seconds: -2)),
            .recording(seconds: 0, level: 1)
        )
    }

    func testTranscribing() {
        XCTAssertEqual(ui(freshState(phase: .transcribing)), .transcribing)
    }

    func testAResultShowsUntilItIsMarkedInserted() {
        // Catches: the `!inputs.display.insertedIds.contains(result.id)` condition.
        let result = BridgeResult(id: "r1", text: "สวัสดี")
        let state = freshState(result: result)
        XCTAssertEqual(ui(state), .result(result))

        let inserted = KeyboardReducer.markingInserted(result, in: KeyboardDisplay())
        XCTAssertEqual(inserted.insertedIds, ["r1"])
        XCTAssertEqual(ui(state, display: inserted), .idle)
    }

    func testAResultThatIsAlreadyInsertedShowsThePhaseNotIdle() {
        // Catches: the result condition losing its `!contains(id)` half: with an empty
        // inserted set a mutated `||` clause stays invisible, but a *non-empty* set with
        // an unrelated id and a result that *was* inserted shows the difference — the
        // state must follow the phase, never the remembered result.
        let result = BridgeResult(id: "r1", text: "done")
        let display = KeyboardDisplay(insertedIds: ["r0", "r1"])
        XCTAssertEqual(
            ui(freshState(phase: .transcribing, result: result), display: display),
            .transcribing
        )
        XCTAssertEqual(
            ui(freshState(phase: .idle, result: result), display: display),
            .idle
        )
    }

    func testAnEmptyResultIsNotShown() {
        // Catches: `!result.text.isEmpty` — an empty transcript must not flash a result.
        XCTAssertEqual(ui(freshState(result: BridgeResult(id: "r1", text: ""))), .idle)
    }

    func testAnOldResultOfASecondTakeStaysInserted() {
        // Catches: replacing `insertedIds` with a single "last id" that a newer insert
        // overwrote — a third poll bringing back an older id would then type it twice.
        let first = BridgeResult(id: "r1", text: "one")
        let second = BridgeResult(id: "r2", text: "two")

        var display = KeyboardReducer.markingInserted(first, in: KeyboardDisplay())
        display = KeyboardReducer.markingInserted(second, in: display)

        // The app still serves the first result (an /ack was lost): not typed again.
        XCTAssertEqual(ui(freshState(result: first), display: display), .idle)
        // A brand new result is typed.
        let third = BridgeResult(id: "r3", text: "three")
        XCTAssertEqual(ui(freshState(result: third), display: display), .result(third))
    }

    // MARK: - Stale heartbeat

    func testAHeartbeatOlderThanThreeSecondsIsNotWarm() {
        // Catches: `now - state.heartbeat > rules.staleHeartbeat` (an `<`, or the 3.0
        // constant) — a dead app must read as "not answering", so the next tap bounces.
        // Exactly 3 s old is still fresh: a state that is *not* idle proves the
        // boundary is `>` and not `>=` (idle would pass either way).
        let fresh = freshState(phase: .recording, seconds: 1)
        XCTAssertEqual(
            KeyboardReducer.uiState(inputs: inputs(fresh, now: now + BridgeTiming.staleHeartbeat)),
            .recording(seconds: 1, level: 0),
            "exactly 3 s old is still fresh"
        )

        let old = freshState(phase: .transcribing).withHeartbeat(now - 3.01)
        XCTAssertEqual(ui(old), .idle)
    }

    func testAStaleStateHidesAResultToo() {
        // Catches: the order — a stale answer is `idle` even if it carries a result; the
        // app will have re-served the result once it is warm again.
        let old = freshState(result: BridgeResult(id: "r1", text: "hi")).withHeartbeat(now - 10)
        XCTAssertEqual(ui(old), .idle)
    }

    func testTheStaleThresholdIsARuleNotALiteral() {
        // Catches: `KeyboardRules.staleHeartbeat` — the reducer reading the rules struct
        // instead of hard-coding 3.0. The same 5 s-old heartbeat is stale under the
        // production rules and fresh under a relaxed 10 s one.
        let recording = freshState(phase: .recording).withHeartbeat(now - 5)
        XCTAssertEqual(ui(recording), .idle)
        XCTAssertEqual(
            KeyboardReducer.uiState(inputs: inputs(recording), rules: KeyboardRules(staleHeartbeat: 10)),
            .recording(seconds: 0, level: 0)
        )
    }

    // MARK: - Messages

    func testAFreshMessageFromADeadAppDoesNotShow() {
        // Catches: the message branch sitting *before* the stale check: an error from an
        // app that has since stopped beating is history, not news.
        let note = KeyboardDisplay.AppMessage(text: "No internet connection", expiresAt: now + 100)
        let dead = replyingAt(now, age: BridgeTiming.staleHeartbeat + 1)
        XCTAssertEqual(ui(dead, display: KeyboardDisplay(note: note)), .idle)
    }

    func testAnAppMessageWinsOverTheIdleThatProducedIt() {
        // Catches: the message branch sitting before the phase branch. `/stop` with a
        // failed take answers `phase: idle, message: "…"`: the keyboard must show it.
        let failed = KeyboardDisplay.AppMessage(text: "Gemini: took too long, try again", expiresAt: now + 4)
        let display = KeyboardDisplay(note: failed)
        let shown: KeyboardUiState = ui(freshState(message: "ignored: the display copy is what the view shows"), display: display)
        XCTAssertEqual(shown.json, #"message("Gemini: took too long, try again", expiresAt: 1004.0)"#)
    }

    func testAMessageIsDroppedAfterFourSeconds() {
        // Catches: `message.expiresAt > inputs.now` and `KeyboardReducer.markingMessage`
        // adding `messageLifetime` (mutant: 40 s, or `>=`).
        var display = KeyboardReducer.markingMessage("No internet connection", at: now, in: KeyboardDisplay())
        // Pruning at the moment of the message must keep it (4 s have not passed).
        display = KeyboardReducer.pruning(display, now: now)
        XCTAssertEqual(display.note?.expiresAt, now + BridgeTiming.messageLifetime)

        // Shown until (not including) 4 s: 3.99 s still shows it. The app kept beating
        // (a real app answers /state every 0.5 s), so only the display clock moved.
        let atFour = now + BridgeTiming.messageLifetime - 0.01
        let shown: KeyboardUiState = KeyboardReducer.uiState(inputs: inputs(replyingAt(atFour), now: atFour, display: display))
        XCTAssertEqual(shown.json, #"message("No internet connection", expiresAt: 1004.0)"#)

        // ...and at exactly 4 s it is gone, so the result/idle state shows again.
        let afterFour = now + BridgeTiming.messageLifetime
        let gone: KeyboardUiState = KeyboardReducer.uiState(inputs: inputs(replyingAt(afterFour), now: afterFour, display: display))
        XCTAssertEqual(gone.json, "idle")
    }

    func testPruningForgetsAnExpiredMessage() {
        let display = KeyboardDisplay(note: .init(text: "x", expiresAt: now))
        XCTAssertNil(KeyboardReducer.pruning(display, now: now).note)
        let young = KeyboardDisplay(note: .init(text: "x", expiresAt: now + 1))
        XCTAssertEqual(KeyboardReducer.pruning(young, now: now).note?.text, "x")
    }

    // MARK: - Priority

    func testAResultBeatsThePhaseThatCarriesIt() {
        // Catches: the result branch moving after the phase switch: the app answers
        // `/stop` as `idle` + `result`, and that pair must show the result.
        let result = BridgeResult(id: "r9", text: "ok")
        XCTAssertEqual(ui(freshState(phase: .idle, result: result)), .result(result))
        XCTAssertEqual(ui(freshState(phase: .transcribing, result: result)), .result(result))
    }

    func testAnInsertedResultFallsBackToThePhase() {
        // Catches: returning `.idle` instead of the phase once a result is inserted —
        // a second take's playback would be hidden for a poll.
        let result = BridgeResult(id: "r9", text: "ok")
        let display = KeyboardReducer.markingInserted(result, in: KeyboardDisplay())
        XCTAssertEqual(
            ui(freshState(phase: .recording, level: 0.1, seconds: 2, result: result), display: display),
            .recording(seconds: 2, level: 0.1)
        )
    }

    // MARK: - Inserting text

    func testLeadingSpaceOnlyAfterAWord() {
        // Catches: every branch of `textToInsert` (the `isWhitespace` test, the `" " +`)
        let result = BridgeResult(id: "r1", text: "สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: "hello"), " สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: "hello "), "สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: "line\n"), "สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: ""), "สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: nil), "สวัสดี")
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: " ") as String?, "สวัสดี")
    }

    func testAnEmptyTranscriptInsertsNothing() {
        // Catches: `guard !text.isEmpty else { return nil }` (the view still acks).
        XCTAssertNil(KeyboardReducer.textToInsert(BridgeResult(id: "r1", text: ""), before: "x"))
    }

    func testTheLeadingSpaceIsARule() {
        // Catches: `KeyboardRules.spaceAfterWord` being ignored.
        let result = BridgeResult(id: "r1", text: "hi")
        let drafty = KeyboardRules(spaceAfterWord: false)
        XCTAssertEqual(KeyboardReducer.textToInsert(result, before: "word", rules: drafty), "hi")
    }

    // MARK: - The wire format

    func testRoundTripKeepsEveryField() throws {
        // Catches: a renamed or dropped JSON key in `jsonData()`/`decode`.
        let original = BridgeState(
            heartbeat: 1_760_000_000.5,
            phase: .recording,
            level: 0.25,
            seconds: 4,
            result: BridgeResult(id: "abc", text: "ทดสอบ ภาษาไทย"),
            message: "Gemini: key rejected",
            micOpenFor: 12
        )
        let decoded = BridgeState.decode(try original.jsonData())
        XCTAssertEqual(decoded, original)
    }

    func testTheWireShapeIsTheOneInTheBrief() throws {
        // Catches: the key names (`v`, `micOpenFor`, `result.id`, `result.text`) and the
        // `null`s — the app and the keyboard must agree on the exact spelling.
        let state = BridgeState(heartbeat: 2, phase: .idle, micOpenFor: 3)
        let json = try state.jsonData()
        let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
        XCTAssertNotNil(object)
        guard let object else { return }

        XCTAssertEqual(object["v"] as? Int, 1)
        XCTAssertEqual(object["heartbeat"] as? Double, 2)
        XCTAssertEqual(object["phase"] as? String, "idle")
        XCTAssertEqual(object["micOpenFor"] as? Double, 3)
        XCTAssertEqual(object["result"] as? NSNull, NSNull())
        XCTAssertEqual(object["message"] as? NSNull, NSNull())
        XCTAssertEqual(Set(object.keys), ["v", "heartbeat", "phase", "level", "seconds", "micOpenFor", "result", "message"])

        let withResult = BridgeState(heartbeat: 1, phase: .idle, result: BridgeResult(id: "i", text: "t"))
        let resultObject = ((try? JSONSerialization.jsonObject(with: try withResult.jsonData())) as? [String: Any])?["result"] as? [String: Any]
        XCTAssertEqual(resultObject?["id"] as? String, "i")
        XCTAssertEqual(resultObject?["text"] as? String, "t")
    }

    func testGarbageIsNoAnswer() {
        // Catches: the decode guards. A version we do not speak must be `nil`, not a
        // best-effort parse (a v2 app could send fields v1 misreads).
        XCTAssertNil(BridgeState.decode(Data("nope".utf8)))
        XCTAssertNil(BridgeState.decode(Data()))
        XCTAssertNil(BridgeState.decode(Data("[]".utf8)))
        XCTAssertNil(BridgeState.decode(Data(#"{"v":1,"heartbeat":1}"#.utf8)), "no phase")
        XCTAssertNil(BridgeState.decode(Data(#"{"v":1,"phase":"idle"}"#.utf8)), "no heartbeat")
        XCTAssertNil(BridgeState.decode(Data(#"{"v":1,"heartbeat":1,"phase":"dancing"}"#.utf8)), "unknown phase")
        XCTAssertNil(BridgeState.decode(Data(#"{"v":2,"heartbeat":1,"phase":"idle"}"#.utf8)), "future version")
    }

    func testAFutureVersionIsRejectedByTheVersionCheckOnly() {
        // Catches: `version == currentVersion` turning into `>=` or being dropped: the
        // rest of this document is valid v1, so only the version guard can reject it.
        let body = Data(#"{"v":2,"heartbeat":1000,"phase":"recording","level":0.1,"seconds":1,"result":null,"message":null,"micOpenFor":1}"#.utf8)
        XCTAssertNil(BridgeState.decode(body))

        let v1 = Data(#"{"v":1,"heartbeat":1000,"phase":"recording","level":0.1,"seconds":1,"result":null,"message":null,"micOpenFor":1}"#.utf8)
        XCTAssertEqual(
            BridgeState.decode(v1),
            BridgeState(heartbeat: 1_000, phase: .recording, level: 0.1, seconds: 1, micOpenFor: 1)
        )
    }
}

private extension KeyboardUiState {
    /// The state as text, so the message-expiry assertions compare through
    /// `XCTAssertEqual(String?, _)` and the failure report names the state that was
    /// actually produced (which is how the `message`-overload trap below was found).
    ///
    /// `KeyboardDisplay.note` is not called `message` for the same reason: an optional
    /// `message` on a struct used next to `KeyboardUiState.message(…)` made
    /// `XCTAssertEqual` compare two `nil`s and pass. Do not rename it back.
    var json: String { String(describing: self) }
}

private extension BridgeState {
    /// Same state, different heartbeat (keeps the tests above in one line).
    func withHeartbeat(_ heartbeat: TimeInterval) -> BridgeState {
        var copy = self
        copy.heartbeat = heartbeat
        return copy
    }
}
