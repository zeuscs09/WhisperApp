import XCTest
@testable import WhisperCore

final class ElevenLabsSttClientTests: XCTestCase {
    private let wav = Data([0x52, 0x49, 0x46, 0x46, 0x01, 0x00])

    private func client(
        _ transport: HTTPTransport,
        key: String? = "test-key",
        model: String = SttProvider.elevenLabs.defaultModel
    ) -> ElevenLabsSttClient {
        ElevenLabsSttClient(
            transport: transport,
            key: { key },
            model: { model },
            boundary: { "WhisperBoundaryTest" }
        )
    }

    // MARK: - Request shape

    func testPostsToTheSpecEndpointWithKeyHeaderAndTimeouts() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        _ = await client(transport).transcribe(wav: wav, language: .auto)

        let call = transport.recordedCalls.first
        XCTAssertEqual(call?.url.absoluteString, "https://api.elevenlabs.io/v1/speech-to-text")
        XCTAssertEqual(call?.headers["xi-api-key"], "test-key")
        XCTAssertEqual(call?.connectTimeout, 15)
        XCTAssertEqual(call?.readTimeout, 60)
        XCTAssertTrue(call?.headers["Content-Type"]?.hasPrefix("multipart/form-data; boundary=") == true)
    }

    func testKeyNeverAppearsInTheURLOrBody() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        _ = await client(transport, key: "sk-secret-value").transcribe(wav: wav, language: .auto)

        let call = transport.recordedCalls.first
        let body = String(decoding: call?.body ?? Data(), as: UTF8.self)
        XCTAssertFalse(call?.url.absoluteString.contains("sk-secret-value") == true)
        XCTAssertFalse(body.contains("sk-secret-value"))
    }

    func testMultipartBodyCarriesModelTagFlagAndTheWavFile() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        _ = await client(transport).transcribe(wav: wav, language: .auto)
        let body = String(decoding: transport.recordedCalls.first?.body ?? Data(), as: UTF8.self)

        XCTAssertTrue(body.contains("name=\"model_id\"\r\n\r\nscribe_v2\r\n"))
        XCTAssertTrue(body.contains("name=\"tag_audio_events\"\r\n\r\nfalse\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertTrue(body.contains("Content-Type: audio/wav\r\n\r\n"))
        XCTAssertTrue(body.hasSuffix("--WhisperBoundaryTest--\r\n"))
    }

    func testLanguageCodeIsSentOnlyForThaiAndEnglish() async {
        for (language, expected) in [(Language.thai, "tha"), (.english, "eng")] {
            let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
            _ = await client(transport).transcribe(wav: wav, language: language)
            let body = String(decoding: transport.recordedCalls.first?.body ?? Data(), as: UTF8.self)
            XCTAssertTrue(body.contains("name=\"language_code\"\r\n\r\n\(expected)\r\n"))
        }

        let autoTransport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        _ = await client(autoTransport).transcribe(wav: wav, language: .auto)
        let autoBody = String(decoding: autoTransport.recordedCalls.first?.body ?? Data(), as: UTF8.self)
        XCTAssertFalse(autoBody.contains("language_code"))
    }

    func testBlankModelFallsBackToTheDefault() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        _ = await client(transport, model: "   ").transcribe(wav: wav, language: .auto)
        let body = String(decoding: transport.recordedCalls.first?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("scribe_v2"))
    }

    // MARK: - Failure table

    func testMissingKeyMakesNoHTTPCall() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        let result = await client(transport, key: nil).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.missingKey))
        XCTAssertEqual(transport.callCount, 0)
    }

    func testWhitespaceOnlyKeyMakesNoHTTPCall() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"hi"}"#))
        let result = await client(transport, key: "   ").transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.missingKey))
        XCTAssertEqual(transport.callCount, 0)
    }

    func testQuotaWordingOnNonSuccessMapsToQuota() async {
        for wording in ["quota exceeded", "out of credits", "billing problem", "payment required"] {
            let transport = FakeTransport(response: HTTPResponse(code: 400, text: wording))
            let result = await client(transport).transcribe(wav: wav, language: .auto)
            XCTAssertEqual(result, .failure(.quota), "wording: \(wording)")
        }
    }

    func test401MapsToKeyRejected() async {
        let transport = FakeTransport(response: HTTPResponse(code: 401, text: "unauthorized"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.keyRejected))
    }

    func test429MapsToRateLimited() async {
        let transport = FakeTransport(response: HTTPResponse(code: 429, text: "slow down"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.rateLimited))
    }

    func testOtherStatusMapsToHttpWithTheCode() async {
        let transport = FakeTransport(response: HTTPResponse(code: 500, text: "boom"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.http(500)))
    }

    func testNetworkErrorMapsToNetwork() async {
        let transport = FakeTransport(error: URLError(.cannotConnectToHost))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.network))
    }

    func testTimeoutMapsToTimeoutNotNetwork() async {
        let transport = FakeTransport(error: URLError(.timedOut))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.timeout))
    }

    func testUnparseableSuccessMapsToBadResponse() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: "not json"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.badResponse))
    }

    func testSuccessWithoutATextFieldMapsToBadResponse() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"language_code":"tha"}"#))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.badResponse))
    }

    // MARK: - Success

    func testTranscriptIsTrimmed() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"  สวัสดี  "}"#))
        let result = await client(transport).transcribe(wav: wav, language: .thai)
        XCTAssertEqual(result, .text("สวัสดี"))
    }

    func testBlankTranscriptIsEmptyNotAFailure() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"text":"   "}"#))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .empty)
    }

    func testBillingWordingInASuccessfulTranscriptIsNotAFailure() async {
        let body = #"{"text":"pay with my credit card"}"#
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: body))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .text("pay with my credit card"))
    }
}
