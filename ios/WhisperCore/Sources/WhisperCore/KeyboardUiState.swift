import Foundation

/// What the keyboard is showing, decided from the app's last answer alone (brief 11).
///
/// One `apply` call per change of inputs — a poll answer, the first tap, coming back
/// after the bounce — so the view controller holds no state machine of its own and
/// every transition is a test on the Mac. The view maps this to colours and labels.
public enum KeyboardUiState: Equatable, Sendable {
    /// No take, the app is warm (or we do not know yet): the mic starts one.
    case idle
    /// The first tap is bouncing to the app ("Opening Whisper…").
    case opening
    /// `phase == .recording` in the app; `seconds`/`level` come straight from it.
    case recording(seconds: TimeInterval, level: Float)
    /// The take is with the provider.
    case transcribing
    /// A transcript is ready and has not been inserted yet. The view inserts it once.
    case result(BridgeResult)
    /// An error from the app, already localised. The view shows it until `expiresAt`.
    case message(String, expiresAt: TimeInterval)
    /// Full Access is off: the mic cannot be used and the settings path is shown.
    case noAccess
}

/// The mutable state the keyboard keeps between events: which results were already
/// typed, and an app message that is on screen until `expiresAt`. Nothing else — the
/// app's `BridgeState` is the state, this is only the view's memory of what it did.
public struct KeyboardDisplay: Equatable, Sendable {
    /// Ids of results already inserted (and, normally, acknowledged).
    public var insertedIds: Set<String>
    /// The app error currently shown, with the `now` after which it is dropped.
    ///
    /// Deliberately **not** called `message`: an optional `message` on a struct here
    /// collides with `KeyboardUiState.message(String, expiresAt:)` in overload
    /// resolution, and `XCTAssertEqual` then silently compares two `nil`s and passes.
    public var note: AppMessage?

    public struct AppMessage: Equatable, Sendable {
        public let text: String
        public let expiresAt: TimeInterval

        public init(text: String, expiresAt: TimeInterval) {
            self.text = text
            self.expiresAt = expiresAt
        }
    }

    public init(insertedIds: Set<String> = [], note: AppMessage? = nil) {
        self.insertedIds = insertedIds
        self.note = note
    }
}

/// Every knob the keyboard reads, as data. Production always uses `production`; a test
/// (or the lead's mutation check) can flip one entry and watch exactly one test fail.
public struct KeyboardRules: Sendable {
    /// A heartbeat older than this is stale (strictly: equal is fresh).
    public var staleHeartbeat: TimeInterval
    /// How long an app message stays on the status row.
    public var messageLifetime: TimeInterval
    /// Insert a leading space when the cursor sits right after non-whitespace.
    public var spaceAfterWord: Bool

    public init(
        staleHeartbeat: TimeInterval = BridgeTiming.staleHeartbeat,
        messageLifetime: TimeInterval = BridgeTiming.messageLifetime,
        spaceAfterWord: Bool = true
    ) {
        self.staleHeartbeat = staleHeartbeat
        self.messageLifetime = messageLifetime
        self.spaceAfterWord = spaceAfterWord
    }

    public static let production = KeyboardRules()
}

/// Inputs to one decision: the app's last answer (`nil` = no answer), whether Full
/// Access is on, and the caller's clock. `now` is always handed in — the reducer never
/// reads the clock itself, which is why no test sleeps.
public struct KeyboardInputs: Sendable {
    public var state: BridgeState?
    public var hasFullAccess: Bool
    public var now: TimeInterval
    public var display: KeyboardDisplay

    public init(state: BridgeState? = nil, hasFullAccess: Bool, now: TimeInterval, display: KeyboardDisplay = KeyboardDisplay()) {
        self.state = state
        self.hasFullAccess = hasFullAccess
        self.now = now
        self.display = display
    }
}

/// The reducer. Pure: same inputs, same outputs; no timers, no network, no `Date`.
public enum KeyboardReducer {
    /// The single place the seven states are decided, in priority order:
    ///
    /// 1. **no Full Access** → `.noAccess` (nothing can be recorded, nothing else matters);
    /// 2. **no answer, or a stale heartbeat** → `.idle` (the app is not warm; the next tap
    ///    bounces to it instead of pretending to record);
    /// 3. **an app message not yet expired** → `.message` (errors win over the take that
    ///    produced them: `/stop` may return `idle` + a message in the very same answer);
    /// 4. **a result whose id was not inserted yet** → `.result`;
    /// 5. the app's **phase** → `.recording` / `.transcribing` / `.idle`.
    public static func uiState(inputs: KeyboardInputs, rules: KeyboardRules = .production) -> KeyboardUiState {
        guard inputs.hasFullAccess else { return .noAccess }

        guard let state = inputs.state else { return .idle }
        if isStale(state, now: inputs.now, rules: rules) { return .idle }

        if let note = inputs.display.note, note.expiresAt > inputs.now {
            return .message(note.text, expiresAt: note.expiresAt)
        }

        if let result = state.result,
           !result.text.isEmpty,
           !inputs.display.insertedIds.contains(result.id) {
            return .result(result)
        }

        switch state.phase {
        case .idle:
            return .idle
        case .recording:
            return .recording(seconds: max(0, state.seconds), level: min(max(state.level, 0), 1))
        case .transcribing:
            return .transcribing
        }
    }

    /// True when the app's heartbeat is too old to trust (suspended, killed, or the
    /// process was replaced). Exactly `staleHeartbeat` old is still fresh.
    public static func isStale(_ state: BridgeState, now: TimeInterval, rules: KeyboardRules = .production) -> Bool {
        now - state.heartbeat > rules.staleHeartbeat
    }

    /// A finished transcript leaves the keyboard's "not inserted yet" set forever: the
    /// same id is never typed twice, even if `/ack` is lost and the app keeps serving it.
    public static func markingInserted(_ result: BridgeResult, in display: KeyboardDisplay) -> KeyboardDisplay {
        var next = display
        next.insertedIds.insert(result.id)
        return next
    }

    /// An error the app localised, on screen until `now + messageLifetime`.
    public static func markingMessage(
        _ text: String,
        at now: TimeInterval,
        in display: KeyboardDisplay,
        rules: KeyboardRules = .production
    ) -> KeyboardDisplay {
        var next = display
        next.note = KeyboardDisplay.AppMessage(text: text, expiresAt: now + rules.messageLifetime)
        return next
    }

    /// Drops a message whose time is up, so a later decision cannot resurrect it.
    public static func pruning(_ display: KeyboardDisplay, now: TimeInterval) -> KeyboardDisplay {
        guard let note = display.note, note.expiresAt <= now else { return display }
        var next = display
        next.note = nil
        return next
    }

    /// What to hand to `insertText`. `nil` means "insert nothing" (an empty transcript),
    /// which the view still acknowledges.
    ///
    /// A leading space is added only when the cursor sits mid-word: `before` is the
    /// host field's `documentContextBeforeInput`, and `nil`/empty means the start of a
    /// field or unknown context, which is inserted as-is.
    public static func textToInsert(
        _ result: BridgeResult,
        before: String?,
        rules: KeyboardRules = .production
    ) -> String? {
        let text = result.text
        guard !text.isEmpty else { return nil }
        guard rules.spaceAfterWord else { return text }
        guard let last = before?.last else { return text }
        if last.isWhitespace || last.isNewline {
            return text
        }
        return " " + text
    }
}
