import XCTest
@testable import WhisperApp

final class ParallelSTTRunnerTests: XCTestCase {
    func testRunsSameAudioThroughBothProvidersAndCompletesPrimaryImmediately() {
        let audioURL = URL(fileURLWithPath: "/tmp/same-audio.wav")
        let primary = STTRegistry.provider(id: "groq")
        let comparison = STTRegistry.provider(id: "gemini")
        var requestedProviders: [String] = []
        var callbacks: [String: (String?) -> Void] = [:]

        let runner = ParallelSTTRunner { url, language, provider, completion in
            XCTAssertEqual(url, audioURL)
            XCTAssertEqual(language, "th")
            requestedProviders.append(provider.id)
            callbacks[provider.id] = completion
        }

        var primaryResult: String?
        var pair: ParallelSTTResult?
        runner.run(
            fileURL: audioURL,
            language: "th",
            primary: primary,
            comparison: comparison,
            onPrimary: { primaryResult = $0 },
            onComplete: { pair = $0 }
        )

        XCTAssertEqual(Set(requestedProviders), Set(["groq", "gemini"]))

        callbacks["groq"]?("สวัสดี Gemini")
        XCTAssertEqual(primaryResult, "สวัสดี Gemini")
        XCTAssertNil(pair)

        callbacks["gemini"]?("สวัสดี Gemini")
        XCTAssertEqual(pair?.primary, "สวัสดี Gemini")
        XCTAssertEqual(pair?.comparison, "สวัสดี Gemini")
    }
}
