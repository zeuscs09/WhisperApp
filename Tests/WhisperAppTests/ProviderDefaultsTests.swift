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
            "stt.compare.enabled",
            "stt.compare.provider",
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

    func testGeminiAudioSTTProviderUsesNativeGeminiAPI() {
        let provider = STTRegistry.provider(id: "gemini")

        XCTAssertEqual(provider.name, "Gemini Audio")
        XCTAssertEqual(provider.defaultEndpoint, "https://generativelanguage.googleapis.com/v1beta/models")
        XCTAssertEqual(provider.defaultModel, "gemini-3.5-flash")
        XCTAssertEqual(provider.envKey, "GEMINI_API_KEY")
        XCTAssertEqual(provider.style, .gemini)
    }

    func testSTTComparisonDefaultsToGeminiAndIsDisabled() {
        XCTAssertFalse(STTComparisonSettings.isEnabled)
        XCTAssertEqual(STTComparisonSettings.providerID, "gemini")
    }
}
