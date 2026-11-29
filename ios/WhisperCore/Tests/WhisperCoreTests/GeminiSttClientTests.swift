import XCTest
@testable import WhisperCore

final class GeminiSttClientTests: XCTestCase {
    private let wav = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x01])

    private func client(
        _ transport: HTTPTransport,
        key: String? = "test-key",
        model: String = SttProvider.gemini.defaultModel
    ) -> GeminiSttClient {
        GeminiSttClient(transport: transport, key: { key }, model: { model })
    }

    private func ok(_ texts: String...) -> HTTPResponse {
        let parts = texts.map { #"{"text":"\#($0)"}"# }.joined(separator: ",")
        return HTTPResponse(code: 200, text: #"{"candidates":[{"content":{"parts":[\#(parts)]}}]}"#)
    }

    private func jsonBody(_ transport: FakeTransport) -> [String: Any] {
        let data = transport.recordedCalls.first?.body ?? Data()
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object ?? [:]
    }

    // MARK: - Request shape

    func testPostsToTheModelEndpointWithTheKeyHeaderAndTimeouts() async {
        let transport = FakeTransport(response: ok("hi"))
        _ = await client(transport).transcribe(wav: wav, language: .auto)

        let call = transport.recordedCalls.first
        XCTAssertEqual(
            call?.url.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent"
        )
        XCTAssertEqual(call?.headers["x-goog-api-key"], "test-key")
        XCTAssertEqual(call?.headers["Content-Type"], "application/json")
        XCTAssertEqual(call?.connectTimeout, 15)
        XCTAssertEqual(call?.readTimeout, 60)
    }

    func testKeyNeverAppearsInTheURLOrBody() async {
        let transport = FakeTransport(response: ok("hi"))
        _ = await client(transport, key: "AIza-secret").transcribe(wav: wav, language: .auto)

        let call = transport.recordedCalls.first
        let body = String(decoding: call?.body ?? Data(), as: UTF8.self)
        XCTAssertFalse(call?.url.absoluteString.contains("AIza-secret") == true)
        XCTAssertFalse(body.contains("AIza-secret"))
        XCTAssertFalse(body.contains("x-goog-api-key"))

        // A failing call must not leak the key into the failure value either.
        let failing = await client(FakeTransport(error: URLError(.timedOut)))
            .transcribe(wav: wav, language: .auto)
        XCTAssertEqual(failing, .failure(.timeout))
        XCTAssertFalse(String(describing: failing).contains("AIza-secret"))
    }

    func testBodyCarriesThePromptBase64AudioAndMinimalThinking() async {
        let transport = FakeTransport(response: ok("hi"))
        _ = await client(transport).transcribe(wav: wav, language: .thai)
        let body = jsonBody(transport)

        let contents = body["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: Any]]
        XCTAssertEqual(contents?.first?["role"] as? String, "user")
        XCTAssertEqual(parts?.first?["text"] as? String, GeminiSttClient.transcriptionPrompt(language: .thai))

        let inline = parts?.last?["inline_data"] as? [String: Any]
        XCTAssertEqual(inline?["mime_type"] as? String, "audio/wav")
        XCTAssertEqual(inline?["data"] as? String, wav.base64EncodedString())

        let config = body["generationConfig"] as? [String: Any]
        let thinking = config?["thinkingConfig"] as? [String: Any]
        XCTAssertEqual(thinking?["thinkingLevel"] as? String, "minimal")
    }

    func testTheLanguageHintDiffersPerMode() async {
        let hints = Language.allCases.map { GeminiSttClient.transcriptionPrompt(language: $0) }
        XCTAssertEqual(Set(hints).count, Language.allCases.count)
        XCTAssertTrue(hints[0].contains("Thai and English"))
        XCTAssertTrue(hints[1].contains("primary language is Thai"))
        XCTAssertTrue(hints[2].contains("primary language is English"))
    }

    func testBlankModelFallsBackToTheDefault() async {
        let transport = FakeTransport(response: ok("hi"))
        _ = await client(transport, model: "  ").transcribe(wav: wav, language: .auto)
        XCTAssertTrue(transport.recordedCalls.first?.url.absoluteString.contains("gemini-3.5-flash") == true)
    }

    // MARK: - Failure table

    func testMissingKeyMakesNoHTTPCall() async {
        let transport = FakeTransport(response: ok("hi"))
        let result = await client(transport, key: nil).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.missingKey))
        XCTAssertEqual(transport.callCount, 0)
    }

    func testTheRealBillingBodyOn403MapsToQuota() async {
        let transport = FakeTransport(response: HTTPResponse(code: 403, text: realGeminiBillingBody))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.quota))
    }

    func test403WithoutBillingWordingMapsToKeyRejected() async {
        let body = #"{"error":{"code":403,"status":"PERMISSION_DENIED"}}"#
        let transport = FakeTransport(response: HTTPResponse(code: 403, text: body))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.keyRejected))
    }

    func test400WithInvalidApiKeyMapsToKeyRejected() async {
        let body = #"{"error":{"code":400,"status":"INVALID_ARGUMENT","message":"API key not valid. Please pass a valid API_KEY_INVALID key."}}"#
        let transport = FakeTransport(response: HTTPResponse(code: 400, text: body))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.keyRejected))
    }

    func test401MapsToKeyRejected() async {
        let transport = FakeTransport(response: HTTPResponse(code: 401, text: "unauthorized"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.keyRejected))
    }

    func test400WithoutKeyWordingMapsToHttp400() async {
        let transport = FakeTransport(response: HTTPResponse(code: 400, text: #"{"error":"bad audio"}"#))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.http(400)))
    }

    func test429MapsToRateLimited() async {
        let transport = FakeTransport(response: HTTPResponse(code: 429, text: "quota per minute"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.rateLimited))
    }

    func testOtherStatusMapsToHttpWithTheCode() async {
        let transport = FakeTransport(response: HTTPResponse(code: 500, text: "boom"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.http(500)))
    }

    func testNetworkErrorMapsToNetwork() async {
        let transport = FakeTransport(error: URLError(.networkConnectionLost))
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

    func testSuccessWithoutCandidatesMapsToBadResponse() async {
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: #"{"promptFeedback":{}}"#))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .failure(.badResponse))
    }

    // MARK: - Success

    func testMultiPartTextIsJoined() async {
        let transport = FakeTransport(response: ok("hello ", "world"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .text("hello world"))
    }

    func testTranscriptIsTrimmed() async {
        let transport = FakeTransport(response: ok("  สวัสดีครับ  "))
        let result = await client(transport).transcribe(wav: wav, language: .thai)
        XCTAssertEqual(result, .text("สวัสดีครับ"))
    }

    func testSilentTakeWithNoPartsIsEmpty() async {
        let body = #"{"candidates":[{"content":{}}]}"#
        let transport = FakeTransport(response: HTTPResponse(code: 200, text: body))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .empty)
    }

    func testBillingWordingInASuccessfulTranscriptIsNotAFailure() async {
        let transport = FakeTransport(response: ok("send the billing invoice"))
        let result = await client(transport).transcribe(wav: wav, language: .auto)
        XCTAssertEqual(result, .text("send the billing invoice"))
    }
}
