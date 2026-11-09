import Foundation

/// Transcribe audio via cloud STT — supports multiple providers (ElevenLabs Scribe / OpenAI / Groq / Custom)
/// via STTSettings — see STTProvider.swift
class CloudTranscriptionService {
    private var provider: STTProvider { STTSettings.current }

    var isAvailable: Bool { STTSettings.key(for: provider) != nil }

    /// Convert app language → language code based on provider style.
    /// - elevenlabs uses ISO 639-3 (tha/eng)  ·  openAI/Groq uses ISO 639-1 (th/en)
    /// - "auto" → nil (let the provider auto-detect)
    private func langCode(_ language: String, style: STTProvider.Style) -> String? {
        guard let lang = Languages.find(language) else { return nil }
        if lang.code == "auto" { return nil }
        return (style == .elevenlabs) ? lang.iso3 : lang.code
    }

    /// `.success(nil)` means the provider answered but heard no speech.
    func transcribe(
        fileURL: URL,
        language: String,
        using requestedProvider: STTProvider? = nil,
        completion: @escaping (Result<String?, STTFailure>) -> Void
    ) {
        let p = requestedProvider ?? provider
        guard let key = STTSettings.key(for: p) else {
            print("❌ No key found for \(p.name) (configure in Settings or set env \(p.envKey))")
            completion(.failure(.missingKey)); return
        }
        guard let endpoint = STTSettings.endpoint(for: p) else {
            print("❌ Invalid endpoint for \(p.name)")
            completion(.failure(.invalidEndpoint)); return
        }
        guard let fileData = try? Data(contentsOf: fileURL) else {
            completion(.failure(.unreadableAudio)); return
        }

        if p.style == .gemini {
            transcribeWithGemini(
                fileData: fileData,
                language: language,
                provider: p,
                key: key,
                completion: completion
            )
            return
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 120

        // Auth header + field names vary by style
        switch p.style {
        case .elevenlabs:
            req.setValue(key, forHTTPHeaderField: "xi-api-key")
        case .openAI:
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .gemini:
            break
        }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        // Field names differ: ElevenLabs = model_id/language_code, OpenAI-style = model/language
        let modelField = (p.style == .elevenlabs) ? "model_id" : "model"
        let langField  = (p.style == .elevenlabs) ? "language_code" : "language"

        field(modelField, STTSettings.model(for: p))
        if let lang = langCode(language, style: p.style) {
            field(langField, lang)
        }
        if p.style == .openAI {
            field(
                "prompt",
                STTContextPrompt.make(
                    language: language,
                    dictionaryHint: CorrectionDictionary.shared.hintForPrompt
                )
            )
        }

        // Audio file
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                print("❌ \(p.name) error: \(error.localizedDescription)")
                completion(.failure(.network)); return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let failure = STTFailure.fromHTTP(statusCode: code, data: data ?? Data()) {
                print("❌ \(p.name) failed (code \(code))")
                completion(.failure(failure)); return
            }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.success(nil)); return
            }
            // Both styles return { "text": "..." }
            if let text = json["text"] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                completion(.success(trimmed.isEmpty ? nil : trimmed))
            } else {
                print("❌ \(p.name) response: \(json)")
                completion(.success(nil))
            }
        }.resume()
    }

    private func transcribeWithGemini(
        fileData: Data,
        language: String,
        provider: STTProvider,
        key: String,
        completion: @escaping (Result<String?, STTFailure>) -> Void
    ) {
        let request: URLRequest
        do {
            request = try GeminiAudioAPI.makeRequest(
                endpoint: STTSettings.endpointString(for: provider),
                model: STTSettings.model(for: provider),
                apiKey: key,
                audioData: fileData,
                language: language,
                dictionaryHint: CorrectionDictionary.shared.hintForPrompt
            )
        } catch {
            print("❌ \(provider.name) request: \(error.localizedDescription)")
            completion(.failure(.invalidEndpoint))
            return
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                print("❌ \(provider.name) error: \(error.localizedDescription)")
                completion(.failure(.network))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let failure = STTFailure.fromHTTP(statusCode: code, data: data ?? Data()) {
                print("❌ \(provider.name) failed (code \(code))")
                completion(.failure(failure))
                return
            }
            completion(.success(data.flatMap(GeminiAudioAPI.extractText(from:))))
        }.resume()
    }
}
