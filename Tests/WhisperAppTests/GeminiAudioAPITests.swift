import XCTest
@testable import WhisperApp

final class GeminiAudioAPITests: XCTestCase {
    func testBuildRequestUsesNativeGeminiEndpointAndInlineWAV() throws {
        let request = try GeminiAudioAPI.makeRequest(
            endpoint: "https://generativelanguage.googleapis.com/v1beta/models",
            model: "gemini-3.5-flash",
            apiKey: "test-key",
            audioData: Data([0x52, 0x49, 0x46, 0x46]),
            language: "th",
            dictionaryHint: "- โพลไทมิกซ์ -> พูดไทยมิกซ์"
        )

        XCTAssertEqual(
            request.url?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "test-key")
        XCTAssertEqual(request.httpMethod, "POST")

        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
        let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
        let prompt = try XCTUnwrap(parts.first?["text"] as? String)
        let inlineData = try XCTUnwrap(parts.last?["inline_data"] as? [String: Any])
        let generationConfig = try XCTUnwrap(json["generationConfig"] as? [String: Any])
        let thinkingConfig = try XCTUnwrap(generationConfig["thinkingConfig"] as? [String: Any])

        XCTAssertTrue(prompt.contains("Thai"))
        XCTAssertTrue(prompt.contains("English"))
        XCTAssertTrue(prompt.contains("โพลไทมิกซ์ -> พูดไทยมิกซ์"))
        XCTAssertEqual(inlineData["mime_type"] as? String, "audio/wav")
        XCTAssertEqual(inlineData["data"] as? String, "UklGRg==")
        XCTAssertEqual(thinkingConfig["thinkingLevel"] as? String, "minimal")
        XCTAssertNil(generationConfig["temperature"])
    }

    func testExtractTextJoinsCandidateTextParts() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "candidates": [[
                "content": [
                    "parts": [
                        ["text": "สวัสดี "],
                        ["text": "Gemini"],
                    ],
                ],
            ]],
        ])

        XCTAssertEqual(GeminiAudioAPI.extractText(from: data), "สวัสดี Gemini")
    }

    func testExtractTextReturnsNilForBlockedOrMalformedResponse() {
        XCTAssertNil(GeminiAudioAPI.extractText(from: Data("{}".utf8)))
    }
}
