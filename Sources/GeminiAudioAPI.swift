import Foundation

enum GeminiAudioAPI {
    enum RequestError: Error {
        case invalidEndpoint
        case invalidBody
    }

    static func makeRequest(
        endpoint: String,
        model: String,
        apiKey: String,
        audioData: Data,
        language: String,
        dictionaryHint: String
    ) throws -> URLRequest {
        let base = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/\(model):generateContent") else {
            throw RequestError.invalidEndpoint
        }

        let context = STTContextPrompt.make(
            language: language,
            dictionaryHint: dictionaryHint
        )
        let prompt = transcriptionPrompt(language: language) + "\n\nContext: " + context

        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inline_data": [
                        "mime_type": "audio/wav",
                        "data": audioData.base64EncodedString(),
                    ]],
                ],
            ]],
            "generationConfig": [
                "thinkingConfig": [
                    "thinkingLevel": "minimal",
                ],
            ],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            throw RequestError.invalidBody
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = data
        return request
    }

    static func extractText(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return nil
        }
        let text = parts.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func transcriptionPrompt(language: String) -> String {
        let languageHint: String
        switch language {
        case "th":
            languageHint = "The primary language is Thai, with possible English words and technical terms."
        case "en":
            languageHint = "The primary language is English, with possible words from other languages."
        default:
            languageHint = "The speaker may use Thai and English in the same utterance."
        }

        return """
        Transcribe the audio verbatim. Preserve Thai and English code-switching exactly as spoken.
        Do not translate, summarize, answer, or explain. Return only the transcription.
        \(languageHint)
        """
    }
}
