import Foundation

/// ElevenLabs Scribe speech-to-text (spec 2.4), mirroring Android's
/// `ElevenLabsSttClient` + `ElevenLabsRequest`.
///
/// The API key is provided lazily on every call, never stored here, and is never
/// included in any failure, thrown error or log line.
public struct ElevenLabsSttClient: SttClient {
    public static let endpoint = "https://api.elevenlabs.io/v1/speech-to-text"
    public static let connectTimeout: TimeInterval = 15
    public static let readTimeout: TimeInterval = 60

    private let transport: HTTPTransport
    private let keyProvider: @Sendable () -> String?
    private let modelProvider: @Sendable () -> String
    private let boundaryProvider: @Sendable () -> String

    public init(
        transport: HTTPTransport,
        key: @escaping @Sendable () -> String?,
        model: @escaping @Sendable () -> String,
        boundary: @escaping @Sendable () -> String = { ElevenLabsSttClient.randomBoundary() }
    ) {
        self.transport = transport
        self.keyProvider = key
        self.modelProvider = model
        self.boundaryProvider = boundary
    }

    public func transcribe(wav: Data, language: Language) async -> SttResult {
        guard let key = keyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .failure(.missingKey)
        }

        let model = modelProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        let request = ElevenLabsRequest.build(
            apiKey: key,
            wav: wav,
            modelId: model.isEmpty ? SttProvider.elevenLabs.defaultModel : model,
            language: language,
            boundary: boundaryProvider()
        )

        let response: HTTPResponse
        do {
            response = try await transport.post(
                url: request.url,
                headers: request.headers,
                body: request.body,
                connectTimeout: Self.connectTimeout,
                readTimeout: Self.readTimeout
            )
        } catch {
            return .failure(Self.failure(for: error))
        }

        return mapResponse(response)
    }

    /// A timeout is its own failure; every other transport error is "network".
    static func failure(for error: Error) -> SttFailure {
        switch TransportError.from(error) {
        case .timedOut: return .timeout
        case .network: return .network
        }
    }

    private func mapResponse(_ response: HTTPResponse) -> SttResult {
        let bodyText = String(decoding: response.body, as: UTF8.self)

        // Wording is only ever checked on a non-2xx body: a transcript may well say
        // "pay with my credit card" (spec 2.4).
        if !(200..<300).contains(response.code) {
            let lower = bodyText.lowercased()
            if lower.contains("quota")
                || lower.contains("credit")
                || lower.contains("billing")
                || lower.contains("payment") {
                return .failure(.quota)
            }
            switch response.code {
            case 401: return .failure(.keyRejected)
            case 429: return .failure(.rateLimited)
            default: return .failure(.http(response.code))
            }
        }

        guard let data = bodyText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = root["text"] as? String else {
            return .failure(.badResponse)
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .empty : .text(trimmed)
    }

    public static func randomBoundary() -> String {
        "WhisperBoundary" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}

/// A fully built HTTP request: one value so the headers share the body's boundary.
public struct MultipartRequest: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let body: Data

    public init(url: URL, headers: [String: String], body: Data) {
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// Builds the exact multipart/form-data body for ElevenLabs Scribe, split out so
/// tests can assert on it byte for byte. The boundary is supplied by the caller.
public enum ElevenLabsRequest {
    private static let crlf = "\r\n"

    public static func build(
        apiKey: String,
        wav: Data,
        modelId: String,
        language: Language,
        boundary: String
    ) -> MultipartRequest {
        var body = Data()
        body.appendField(boundary: boundary, name: "model_id", value: modelId)
        if let code = language.elevenLabsCode {
            body.appendField(boundary: boundary, name: "language_code", value: code)
        }
        body.appendField(boundary: boundary, name: "tag_audio_events", value: "false")
        body.appendFile(boundary: boundary, wav: wav)
        body.appendUTF8("--\(boundary)--\(crlf)")

        let headers = [
            "xi-api-key": apiKey,
            "Accept": "application/json",
            "Content-Type": "multipart/form-data; boundary=\(boundary)",
        ]
        // The endpoint is a compile-time constant, so this always parses.
        let url = URL(string: ElevenLabsSttClient.endpoint) ?? URL(string: "https://api.elevenlabs.io") ?? URL(fileURLWithPath: "/")
        return MultipartRequest(url: url, headers: headers, body: body)
    }
}

private extension Data {
    mutating func appendUTF8(_ text: String) {
        append(contentsOf: Array(text.utf8))
    }

    mutating func appendField(boundary: String, name: String, value: String) {
        appendUTF8("--\(boundary)\r\n")
        appendUTF8("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        appendUTF8("\(value)\r\n")
    }

    mutating func appendFile(boundary: String, wav: Data) {
        appendUTF8("--\(boundary)\r\n")
        appendUTF8("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n")
        appendUTF8("Content-Type: audio/wav\r\n\r\n")
        append(wav)
        appendUTF8("\r\n")
    }
}
