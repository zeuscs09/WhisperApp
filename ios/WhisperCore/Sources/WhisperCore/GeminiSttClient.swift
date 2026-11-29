import Foundation

/// Google Gemini audio transcription, mirroring the Mac app's `GeminiAudioAPI`
/// and Android's `GeminiSttClient` (brief 05).
///
/// `POST https://generativelanguage.googleapis.com/v1beta/models/<model>:generateContent`
/// with the key in the `x-goog-api-key` header — never in the URL, body, error value
/// or log line.
public struct GeminiSttClient: SttClient {
    public static let endpointPrefix = "https://generativelanguage.googleapis.com/v1beta/models/"
    public static let connectTimeout: TimeInterval = 15
    public static let readTimeout: TimeInterval = 60

    private let transport: HTTPTransport
    private let keyProvider: @Sendable () -> String?
    private let modelProvider: @Sendable () -> String

    public init(
        transport: HTTPTransport,
        key: @escaping @Sendable () -> String?,
        model: @escaping @Sendable () -> String
    ) {
        self.transport = transport
        self.keyProvider = key
        self.modelProvider = model
    }

    public func transcribe(wav: Data, language: Language) async -> SttResult {
        guard let key = keyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .failure(.missingKey)
        }

        let model = modelProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        let request = GeminiRequest.build(
            apiKey: key,
            model: model.isEmpty ? SttProvider.gemini.defaultModel : model,
            wav: wav,
            language: language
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
            return .failure(ElevenLabsSttClient.failure(for: error))
        }

        return mapResponse(response)
    }

    private func mapResponse(_ response: HTTPResponse) -> SttResult {
        let bodyText = String(decoding: response.body, as: UTF8.self)

        if !(200..<300).contains(response.code) {
            let lower = bodyText.lowercased()
            // Billing wording wins over the status code: the owner's real case is a
            // 403 PERMISSION_DENIED carrying "issues with your billing account".
            if lower.contains("billing") {
                return .failure(.quota)
            }
            switch response.code {
            case 400:
                return lower.contains("api_key_invalid") ? .failure(.keyRejected) : .failure(.http(400))
            case 401, 403:
                return .failure(.keyRejected)
            case 429:
                return .failure(.rateLimited)
            default:
                return .failure(.http(response.code))
            }
        }

        guard let data = bodyText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]] else {
            return .failure(.badResponse)
        }

        let trimmed = Self.transcript(of: candidates).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .empty : .text(trimmed)
    }

    /// Joins `candidates[0].content.parts[*].text`. A candidate without parts is a
    /// silent take (empty string); a missing `candidates` array is handled by the
    /// caller as `badResponse`.
    static func transcript(of candidates: [[String: Any]]) -> String {
        guard let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return ""
        }
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    /// Android's `GeminiSttClient.transcriptionPrompt`, which is the Mac app's
    /// `transcriptionPrompt(language:)` without the dictionary context.
    public static func transcriptionPrompt(language: Language) -> String {
        let hint: String
        switch language {
        case .thai:
            hint = "The primary language is Thai, with possible English words and technical terms."
        case .english:
            hint = "The primary language is English, with possible words from other languages."
        case .auto:
            hint = "The speaker may use Thai and English in the same utterance."
        }
        return "Transcribe the audio verbatim. Preserve Thai and English code-switching exactly as spoken.\n"
            + "Do not translate, summarize, answer, or explain. Return only the transcription.\n"
            + hint
    }
}

/// A fully built Gemini request: URL, headers and body are produced together.
public struct GeminiHttpRequest: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let body: Data

    public init(url: URL, headers: [String: String], body: Data) {
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// Builds the Gemini `generateContent` request (split out so tests can inspect it).
public enum GeminiRequest {
    public static func build(
        apiKey: String,
        model: String,
        wav: Data,
        language: Language
    ) -> GeminiHttpRequest {
        let prompt = GeminiSttClient.transcriptionPrompt(language: language)
        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inline_data": [
                        "mime_type": "audio/wav",
                        "data": wav.base64EncodedString(),
                    ]],
                ],
            ]],
            "generationConfig": [
                "thinkingConfig": [
                    "thinkingLevel": "minimal",
                ],
            ],
        ]

        let bodyData = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        let headers = [
            "Content-Type": "application/json",
            "x-goog-api-key": apiKey,
        ]
        let url = URL(string: GeminiSttClient.endpointPrefix + model + ":generateContent")
            ?? URL(fileURLWithPath: "/")
        return GeminiHttpRequest(url: url, headers: headers, body: bodyData)
    }
}
