import Foundation

/// The JSON the app serves on `127.0.0.1:48123` and the keyboard polls (brief 11).
///
/// This is the **only** thing that crosses between the app and the keyboard: a free
/// Apple ID cannot use App Groups, so the app runs a tiny HTTP server on loopback
/// instead. Nothing here is secret — no key, no audio, no settings. Any app on the
/// device can reach loopback, which is why the channel stays exactly this small (see
/// `ios/App/NOTES.md`, "The bridge channel").
public struct BridgeState: Equatable, Sendable {
    /// Protocol version. A mismatch is answered by treating the state as unreadable.
    public static let currentVersion = 1

    /// What the app is doing right now.
    public enum Phase: String, Equatable, Sendable {
        /// Mic warm, nothing recording.
        case idle
        /// A take is being collected.
        case recording
        /// The take is with the provider.
        case transcribing
    }

    /// The protocol version the app sent.
    public var version: Int
    /// Unix seconds, refreshed every second while the app runs. Older than
    /// `BridgeTiming.staleHeartbeat` means the app is suspended or dead.
    public var heartbeat: TimeInterval
    public var phase: Phase
    /// Current input level, 0…1 (0 unless `phase == .recording`).
    public var level: Float
    /// Seconds in the current take (0 unless recording).
    public var seconds: TimeInterval
    /// The finished transcript waiting to be inserted, if any.
    public var result: BridgeResult?
    /// An error already localised by the app (the keyboard never maps messages).
    public var message: String?
    /// Seconds the microphone has been open; `0` when it is closed.
    public var micOpenFor: TimeInterval

    public init(
        version: Int = BridgeState.currentVersion,
        heartbeat: TimeInterval,
        phase: Phase,
        level: Float = 0,
        seconds: TimeInterval = 0,
        result: BridgeResult? = nil,
        message: String? = nil,
        micOpenFor: TimeInterval = 0
    ) {
        self.version = version
        self.heartbeat = heartbeat
        self.phase = phase
        self.level = level
        self.seconds = seconds
        self.result = result
        self.message = message
        self.micOpenFor = micOpenFor
    }
}

/// One transcript, identified by a UUID so the keyboard can insert each one exactly
/// once: it calls `GET /ack?id=` after inserting, and remembers the last id either way.
public struct BridgeResult: Equatable, Sendable {
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }

    /// A fresh result with a random id.
    public init(text: String) {
        self.init(id: UUID().uuidString, text: text)
    }
}

// MARK: - JSON

public extension BridgeState {
    /// The wire format, written out by hand: no `Codable` on the model (the app and the
    /// tests both go through these functions), `null` for an absent result/message, and
    /// `v` as the version key, as in the brief.
    func jsonData() throws -> Data {
        var object: [String: Any] = [
            "v": version,
            "heartbeat": heartbeat,
            "phase": phase.rawValue,
            "level": Double(level),
            "seconds": seconds,
            "micOpenFor": micOpenFor,
        ]
        // `NSNull()`, not `nil`: `JSONSerialization` *drops* a key whose value is `nil`
        // (verified on this toolchain), and the brief's shape needs an explicit `null`.
        object["result"] = result.map { ["id": $0.id, "text": $0.text] as [String: Any] } as Any? ?? NSNull()
        object["message"] = message as Any? ?? NSNull()
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// The body as text. Every value in the object is a Foundation type, so the
    /// serialiser cannot fail; the empty-object fallback is there only to avoid a `!`.
    func jsonString() -> String {
        guard let data = try? jsonData(),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// Parses a `/state` body. Anything wrong (not JSON, not an object, wrong types, a
    /// version we do not speak, an unknown phase) is `nil`: the keyboard then shows
    /// "not answered" and offers the bounce again, which is the safe reaction.
    static func decode(_ data: Data) -> BridgeState? {
        guard
            let any = try? JSONSerialization.jsonObject(with: data),
            let object = any as? [String: Any],
            let version = intValue(object["v"]),
            version == currentVersion,
            let heartbeat = numberValue(object["heartbeat"]),
            let phaseText = object["phase"] as? String,
            let phase = Phase(rawValue: phaseText)
        else {
            return nil
        }

        var result: BridgeResult?
        if let raw = object["result"] as? [String: Any],
           let id = raw["id"] as? String,
           let text = raw["text"] as? String {
            result = BridgeResult(id: id, text: text)
        }

        return BridgeState(
            version: version,
            heartbeat: heartbeat,
            phase: phase,
            level: Float(numberValue(object["level"]) ?? 0),
            seconds: numberValue(object["seconds"]) ?? 0,
            result: result,
            message: object["message"] as? String,
            micOpenFor: numberValue(object["micOpenFor"]) ?? 0
        )
    }

    private static func numberValue(_ any: Any?) -> Double? {
        switch any {
        case let value as Double: return value
        case let value as Int: return Double(value)
        case let value as NSNumber: return value.doubleValue
        default: return nil
        }
    }

    private static func intValue(_ any: Any?) -> Int? {
        guard let value = numberValue(any) else { return nil }
        return Int(value)
    }
}

// MARK: - Timing

/// Every interval the bridge deals in, in one place so the keyboard, the app and the
/// tests cannot drift from each other. All of them are plain constants: nothing here
/// waits, and no test ever sleeps.
public enum BridgeTiming {
    /// How often the keyboard polls while visible.
    public static let pollInterval: TimeInterval = 0.5
    /// Per-request timeout. A keyboard that hangs would freeze the field it types into.
    public static let requestTimeout: TimeInterval = 1.5
    /// A heartbeat older than this means the app is not warm (suspended or dead): the
    /// keyboard offers the bounce instead of pretending it can record.
    public static let staleHeartbeat: TimeInterval = 3.0
    /// A finished result stays available this long so a late poll cannot lose it.
    public static let resultLifetime: TimeInterval = 60.0
    /// The app closes the mic (and releases the session) after this long with no take.
    public static let micIdleTimeout: TimeInterval = 300.0
    /// How long the mic tap waits for the app to answer before bouncing to it.
    public static let startAnswerTimeout: TimeInterval = 1.0
    /// How long an app message stays on the keyboard's status row.
    public static let messageLifetime: TimeInterval = 4.0
    /// The interval the app refreshes `heartbeat` at; `staleHeartbeat` is three of them.
    public static let heartbeatInterval: TimeInterval = 1.0
}
