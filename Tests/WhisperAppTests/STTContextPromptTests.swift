import XCTest
@testable import WhisperApp

final class STTContextPromptTests: XCTestCase {
    func testThaiPromptIncludesCodeSwitchingAndDictionarySpellings() {
        let prompt = STTContextPrompt.make(
            language: "th",
            dictionaryHint: "- โพลไทมิกซ์ -> พูดไทยมิกซ์\n- เจมมินาย -> Gemini"
        )

        XCTAssertTrue(prompt.contains("Thai-English"))
        XCTAssertTrue(prompt.contains("โพลไทมิกซ์ -> พูดไทยมิกซ์"))
        XCTAssertTrue(prompt.contains("เจมมินาย -> Gemini"))
    }

    func testPromptIsBoundedForWhisperPromptLimits() {
        let prompt = STTContextPrompt.make(
            language: "th",
            dictionaryHint: String(repeating: "ศัพท์เทคนิค ", count: 200)
        )

        XCTAssertLessThanOrEqual(prompt.count, 500)
    }
}
