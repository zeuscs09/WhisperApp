import XCTest
@testable import WhisperApp

final class LanguageDefaultsTests: XCTestCase {
    func testDictationStartsInAutoDetectForCodeMixedThaiEnglishSpeech() {
        let controller = DictationController()

        XCTAssertEqual(controller.language, "auto")
    }
}
