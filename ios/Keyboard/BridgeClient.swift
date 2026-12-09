import Foundation
import WhisperCore

/// Talking to the app's loopback bridge from the keyboard (brief 11).
///
/// One `URLSession` per keyboard, tiny requests, `BridgeTiming.requestTimeout` per call
/// and no caching. Every call hands the answer back on the main actor; a failed request
/// is `result(nil)`, which the reducer reads as "the app is not answering".
@MainActor
final class BridgeClient {
    /// The outcome of one request: the parsed state, or no answer.
    enum Result {
        case answer(BridgeState)
        case noAnswer
    }

    private let session: URLSession
    private let base: URL?

    init(port: UInt16 = BridgeHTTP.port, host: String = "127.0.0.1") {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = BridgeTiming.requestTimeout
        configuration.timeoutIntervalForResource = BridgeTiming.requestTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        self.session = URLSession(configuration: configuration)
        self.base = URL(string: "http://\(host):\(port)")
    }

    // MARK: Actions

    /// Poll. Also the "is the app there?" check before a bounce (with a short timeout
    /// of its own — see `liveFetch`).
    func state(timeout: TimeInterval? = nil) async -> Result {
        await get("/state", timeout: timeout)
    }

    func start() async -> Result {
        await get("/start")
    }

    func stop() async -> Result {
        await get("/stop")
    }

    func cancel() async -> Result {
        await get("/cancel")
    }

    /// Tells the app the result `id` was typed. The reply is ignored beyond "did it
    /// answer"; a lost ack only means the app re-serves it (the keyboard remembers ids).
    func ack(id: String) async {
        _ = await get("/ack?id=\(id)")
    }

    // MARK: Transport

    private func get(_ path: String, timeout: TimeInterval? = nil) async -> Result {
        guard let base, let pathStart = path.firstIndex(of: "/") else { return .noAnswer }

        let full = path[pathStart...]
        let url: URL?
        if let questionMark = full.firstIndex(of: "?") {
            let encodedPath = full[..<questionMark]
                .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(full[..<questionMark])
            let rawQuery = full[full.index(after: questionMark)...]
            var allowed = CharacterSet.urlQueryAllowed
            // The id is a UUID, but keep `+&=%#` literal so the server's strict decoder
            // sees exactly what was sent.
            allowed.remove(charactersIn: "+&=%#")
            let encodedQuery = rawQuery.addingPercentEncoding(withAllowedCharacters: allowed) ?? String(rawQuery)
            url = URL(string: "\(base.absoluteString)\(encodedPath)?\(encodedQuery)")
        } else {
            let encodedPath = full.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(full)
            url = URL(string: "\(base.absoluteString)\(encodedPath)")
        }
        guard let url else { return .noAnswer }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let timeout {
            request.timeoutInterval = timeout
        }

        do {
            let (data, _) = try await session.data(for: request)
            guard let state = BridgeState.decode(data) else { return .noAnswer }
            return .answer(state)
        } catch {
            return .noAnswer
        }
    }
}
