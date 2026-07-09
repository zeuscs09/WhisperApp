import XCTest
@testable import WhisperApp

final class ProviderDefaultsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let defaults = UserDefaults.standard
        [
            "llm.provider",
            "stt.provider",
            "llm.model.typhoon",
            "llm.endpoint.typhoon",
            "stt.model.groq",
            "stt.endpoint.groq",
        ].forEach { defaults.removeObject(forKey: $0) }
    }

    func testDefaultProvidersUseGroqForSTTAndTyphoonForPolish() {
        XCTAssertEqual(STTSettings.current.id, "groq")
        XCTAssertEqual(LLMSettings.current.id, "typhoon")
    }

    func testTyphoonPolishProviderUsesOpenAICompatibleChatAPI() {
        let provider = LLMRegistry.provider(id: "typhoon")

        XCTAssertEqual(provider.name, "Typhoon")
        XCTAssertEqual(provider.defaultEndpoint, "https://api.opentyphoon.ai/v1/chat/completions")
        XCTAssertEqual(provider.defaultModel, "typhoon-v2.1-12b-instruct")
        XCTAssertEqual(provider.envKey, "OPENTYPHOON_API_KEY")
        XCTAssertEqual(provider.style, .openAI)
    }

    func testTyphoonSTTProviderUsesOpenAICompatibleTranscriptionAPI() {
        let provider = STTRegistry.provider(id: "typhoon")

        XCTAssertEqual(provider.name, "Typhoon ASR")
        XCTAssertEqual(provider.defaultEndpoint, "https://api.opentyphoon.ai/v1/audio/transcriptions")
        XCTAssertEqual(provider.defaultModel, "typhoon-asr-realtime")
        XCTAssertEqual(provider.envKey, "OPENTYPHOON_API_KEY")
        XCTAssertEqual(provider.style, .openAI)
    }
}
