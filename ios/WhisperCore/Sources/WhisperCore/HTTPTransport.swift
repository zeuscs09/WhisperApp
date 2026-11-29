import Foundation

/// HTTP response as returned by `HTTPTransport`: status code plus raw body bytes.
public struct HTTPResponse: Equatable, Sendable {
    public let code: Int
    public let body: Data

    public init(code: Int, body: Data) {
        self.code = code
        self.body = body
    }
}

/// How a request failed at the transport layer. Clients map `timedOut` to
/// `SttFailure.timeout` and everything else to `SttFailure.network`.
public enum TransportError: Error, Equatable, Sendable {
    case timedOut
    case network

    /// Maps a `URLSession` failure onto the two cases above.
    public static func from(_ error: Error) -> TransportError {
        guard let urlError = error as? URLError else { return .network }
        return urlError.code == .timedOut ? .timedOut : .network
    }
}

/// The single place the app performs HTTP, so tests can swap in a fake and never
/// touch the network. Timeouts are in seconds.
public protocol HTTPTransport: Sendable {
    func post(
        url: URL,
        headers: [String: String],
        body: Data,
        connectTimeout: TimeInterval,
        readTimeout: TimeInterval
    ) async throws -> HTTPResponse
}

/// The real transport, backed by `URLSession`.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    /// A dedicated session whose request timeout is the long read timeout; the
    /// per-request `timeoutInterval` below narrows it further when needed.
    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.readTimeoutFloor
        configuration.timeoutIntervalForResource = Self.readTimeoutFloor * 2
        self.session = URLSession(configuration: configuration)
    }

    private static let readTimeoutFloor: TimeInterval = 60

    public func post(
        url: URL,
        headers: [String: String],
        body: Data,
        connectTimeout: TimeInterval,
        readTimeout: TimeInterval
    ) async throws -> HTTPResponse {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        // URLRequest carries a single timeout, so use the larger of the two — the
        // read timeout, which is what the owner waits out on a slow Gemini answer.
        // Either way the failure surfaces as `TransportError.timedOut`.
        request.timeoutInterval = max(connectTimeout, readTimeout)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = body

        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return HTTPResponse(code: code, body: data)
        } catch {
            throw TransportError.from(error)
        }
    }
}
