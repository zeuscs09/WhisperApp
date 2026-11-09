import XCTest
@testable import WhisperApp

final class STTFailureTests: XCTestCase {
    private func body(_ message: String) -> Data {
        Data(#"{"error":{"code":403,"message":"\#(message)","status":"PERMISSION_DENIED"}}"#.utf8)
    }

    func testGeminiBillingRejectionIsNotReportedAsNoAudio() {
        let data = body("There are issues with your billing account, please resolve / pay your outstanding balance")

        let failure = STTFailure.fromHTTP(statusCode: 403, data: data)

        XCTAssertEqual(failure, .billing)
        XCTAssertEqual(failure?.message(provider: "Gemini Audio"), "Gemini Audio: billing issue")
    }

    func testSuccessStatusIsNotAFailureSoEmptyTranscriptStillMeansNoAudio() {
        XCTAssertNil(STTFailure.fromHTTP(statusCode: 200, data: Data("{}".utf8)))
    }

    func testStatusCodesMapToSpecificFailures() {
        XCTAssertEqual(STTFailure.fromHTTP(statusCode: 401, data: Data()), .keyRejected)
        XCTAssertEqual(STTFailure.fromHTTP(statusCode: 403, data: body("Forbidden")), .keyRejected)
        XCTAssertEqual(STTFailure.fromHTTP(statusCode: 429, data: Data()), .rateLimited)
        XCTAssertEqual(STTFailure.fromHTTP(statusCode: 500, data: Data()), .http(500))
    }

    func testBillingWordingWinsOverStatusCode() {
        XCTAssertEqual(STTFailure.fromHTTP(statusCode: 429, data: body("Check your billing details")), .billing)
    }

    func testMessagesFitTheStatusPillForNamedProviders() {
        // StatusPill is one line, about 34 characters wide, and truncates the rest.
        let failures: [STTFailure] = [.missingKey, .invalidEndpoint, .unreadableAudio, .keyRejected, .billing, .rateLimited, .network, .http(503)]
        for failure in failures {
            XCTAssertLessThanOrEqual(failure.message(provider: "ElevenLabs Scribe").count, 34)
        }
    }
}
