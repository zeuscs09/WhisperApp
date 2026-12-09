import Foundation

/// The loopback channel the keyboard talks to (brief 11), as pure functions and one
/// small value type. No `Network`, no UIKit: the app's `KeyboardBridge` does the I/O
/// and this file decides *what* to answer, so every branch is testable on the Mac.
///
/// The channel carries `BridgeState` JSON and nothing else — no key, no audio, no
/// settings. See the limit in `ios/App/NOTES.md` ("The bridge channel").
public enum BridgeHTTP {
    /// The port the keyboard polls (the lead's spike used the same one).
    public static let port: UInt16 = 48123

    /// The largest request this channel accepts. Every request it defines is a single
    /// short `GET` line; anything bigger is a client it does not serve.
    public static let maximumRequestBytes = 512

    /// What the router decided for one request.
    public enum Action: Equatable, Sendable {
        case state
        case start
        case stop
        case cancel
        case ack(id: String)
        /// Not a route this channel serves (unknown path, wrong method, garbage).
        case notFound
        /// `/ack` without an `id`.
        case badRequest
    }

    /// The first line of a request, e.g. `GET /state?x=1 HTTP/1.1` → the `Action`.
    ///
    /// Only `GET` is accepted, the path is matched exactly (no prefix matching, so
    /// `/stateXYZ` is a 404), and the query is read only for `/ack?id=`.
    public static func route(requestLine: String) -> Action {
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "GET" else { return .notFound }

        let target = String(parts[1])
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target

        switch path {
        case "/state": return .state
        case "/start": return .start
        case "/stop": return .stop
        case "/cancel": return .cancel
        case "/ack":
            guard let id = query(from: target)["id"], !id.isEmpty else { return .badRequest }
            return .ack(id: id)
        default:
            return .notFound
        }
    }

    /// `?a=b&c=d` → `[a: b, c: d]`: percent-decoded, the first occurrence of a key wins.
    public static func query(from target: String) -> [String: String] {
        guard let questionMark = target.firstIndex(of: "?") else { return [:] }
        let raw = target[target.index(after: questionMark)...]
        var out: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = pieces.first?.removingPercentEncoding, !key.isEmpty else { continue }
            let value = pieces.count > 1 ? (pieces[1].removingPercentEncoding ?? "") : ""
            if out[key] == nil {
                out[key] = value
            }
        }
        return out
    }

    /// A complete HTTP/1.1 reply with `Connection: close`, as bytes.
    public static func response(code: Int, body: String) -> Data {
        let bodyBytes = Data(body.utf8)
        let reason: String
        switch code {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        default: reason = "Not Found"
        }
        let header = "HTTP/1.1 \(code) \(reason)\r\n"
            + "Content-Type: application/json; charset=utf-8\r\n"
            + "Content-Length: \(bodyBytes.count)\r\n"
            + "Cache-Control: no-store\r\n"
            + "Connection: close\r\n\r\n"
        return Data(header.utf8) + bodyBytes
    }

    /// The first line of a request buffer, or `""` when it is not UTF-8 text.
    ///
    /// Splits on any newline (not on `"\n"` alone: a CRLF split that way leaves the
    /// `\r` behind and returns the whole buffer as "one line"), then trims.
    public static func requestLine(from data: Data) -> String {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return "" }
        // Compare Unicode scalars, not `Character`s: Swift's `Character` is a grapheme
        // cluster, and `"\r\n"` is ONE Character that equals neither `"\r"` nor `"\n"`
        // (verified on this toolchain: `"\r" == "\r"` is true but a CRLF grapheme is
        // not), so a Character loop happily runs past the end of the request line.
        var line = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\u{0D}" || scalar == "\u{0A}" { break }
            line.append(scalar)
        }
        return String(line).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The server-side memory of the bridge: the finished transcript still waiting to be
/// inserted, and when it appeared. Pure and clock-injected, like the keyboard reducer.
public struct BridgeResults: Equatable, Sendable {
    private var result: BridgeResult?
    private var addedAt: TimeInterval?

    public init() {}

    /// Publishes a transcript. It replaces any earlier one (the owner has moved on) and
    /// restarts the 60 s clock.
    public mutating func publish(_ text: String, at now: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        result = BridgeResult(text: trimmed)
        addedAt = now
    }

    /// The result to serve at `now`: `nil` once acknowledged or older than
    /// `BridgeTiming.resultLifetime` (a late poll must not lose a result, an ancient one
    /// must not be typed into the next field).
    public mutating func pending(at now: TimeInterval) -> BridgeResult? {
        guard let result, let addedAt else { return nil }
        guard now - addedAt <= BridgeTiming.resultLifetime else {
            self.result = nil
            self.addedAt = nil
            return nil
        }
        return result
    }

    /// Clears a result by id. An unknown id is ignored, so a late `/ack` cannot clear a
    /// newer transcript.
    public mutating func acknowledge(id: String) {
        guard result?.id == id else { return }
        result = nil
        addedAt = nil
    }

    /// Forgets the result without acking (dictation moved back to the main screen).
    public mutating func clear() {
        result = nil
        addedAt = nil
    }

    /// The id waiting to be inserted, if any (for tests and logging).
    public var pendingId: String? { result?.id }
}
