import XCTest
@testable import WhisperCore

/// The server side of the keyboard channel: the router the app answers with, and the
/// transcript memory with its 60 s lifetime (brief 11). Pure, no sockets, no sleeps.
final class KeyboardBridgeServerTests: XCTestCase {
    private let now: TimeInterval = 1_000

    // MARK: Routing

    func testTheFourActionsAndStateAreRouted() {
        // Catches: a renamed path in `BridgeHTTP.route` — the keyboard would get a 404
        // and the owner a dead mic.
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /state HTTP/1.1"), .state)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /start HTTP/1.1"), .start)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /stop HTTP/1.1"), .stop)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /cancel HTTP/1.1"), .cancel)
    }

    func testAckCarriesTheId() {
        // Catches: the `.ack(id:)` case losing its payload or reading the wrong key.
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /ack?id=r1 HTTP/1.1"), .ack(id: "r1"))
        XCTAssertEqual(
            BridgeHTTP.route(requestLine: "GET /ack?id=9F1A-2%20x HTTP/1.1"),
            .ack(id: "9F1A-2 x"),
            "the query value is percent-decoded"
        )
    }

    func testAckWithoutIdIsBadRequest() {
        // Catches: treating `"/ack"` as `.ack(id: "")`, which would clear nothing but
        // answer 200, hiding a keyboard bug from the lead.
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /ack HTTP/1.1"), .badRequest)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /ack?id= HTTP/1.1"), .badRequest)
    }

    func testOnlyExactPathsAndGet() {
        // Catches: prefix matching (`/stateXYZ` serving state) and a missing method check
        // (a POST — a web page or another app probing the port — must not start a take).
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /stateXYZ HTTP/1.1"), .notFound)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "POST /start HTTP/1.1"), .notFound)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "GET /request HTTP/1.1"), .notFound, "the spike's old path is gone")
        XCTAssertEqual(BridgeHTTP.route(requestLine: ""), .notFound)
        XCTAssertEqual(BridgeHTTP.route(requestLine: "garbage"), .notFound)
    }

    func testTheFirstLineIsWhatIsRouted() {
        // Catches: parsing the whole buffer (headers included) instead of the request
        // line — a `GET /stop` inside a header value would then stop a take.
        let request = Data("GET /state HTTP/1.1\r\nHost: 127.0.0.1:48123\r\nX-Note: GET /stop\r\n\r\n".utf8)
        XCTAssertEqual(BridgeHTTP.requestLine(from: request), "GET /state HTTP/1.1")
        XCTAssertEqual(BridgeHTTP.route(requestLine: BridgeHTTP.requestLine(from: request)), .state)
        XCTAssertEqual(BridgeHTTP.requestLine(from: Data([0xFF, 0xFE, 0x00])), "")
    }

    func testTheResponseIsPlainHTTPWithClose() {
        // Catches: a missing `Content-Length` (the keyboard's URLSession would hang
        // until its 1.5 s timeout) or a kept-alive connection.
        let body = #"{"v":1}"#
        let bytes = BridgeHTTP.response(code: 200, body: body)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n"), text)
        XCTAssertTrue(text.contains("Content-Length: \(body.utf8.count)\r\n"), text)
        XCTAssertTrue(text.contains("Connection: close\r\n"), text)
        XCTAssertTrue(text.contains("Cache-Control: no-store\r\n"), text)
        XCTAssertTrue(text.hasSuffix("\r\n\r\n" + body), text)

        let notFound = String(decoding: BridgeHTTP.response(code: 404, body: "x"), as: UTF8.self)
        XCTAssertTrue(notFound.hasPrefix("HTTP/1.1 404 Not Found\r\n"), notFound)
    }

    // MARK: Results

    func testAResultIsServedUntilAcked() {
        // Catches: `pending(at:)` not returning the published result, or `acknowledge`
        // not clearing a matching id — the keyboard would type it forever.
        var results = BridgeResults()
        results.publish("  สวัสดีครับ  ", at: now)
        let pending = results.pending(at: now + 1)
        XCTAssertEqual(pending?.text, "สวัสดีครับ", "trimmed, as the main screen's result is")
        XCTAssertNotNil(pending?.id)

        guard let id = pending?.id else { return }
        results.acknowledge(id: id)
        XCTAssertNil(results.pending(at: now + 1))
    }

    func testAnUnknownAckDoesNotClearANewerResult() {
        // Catches: `acknowledge` clearing unconditionally. A late `/ack` for a previous
        // take must not swallow the transcript that is on screen.
        var results = BridgeResults()
        results.publish("first", at: now)
        let firstId = results.pendingId
        results.publish("second", at: now + 1)

        if let firstId {
            results.acknowledge(id: firstId)
        }
        XCTAssertEqual(results.pending(at: now + 2)?.text, "second")
    }

    func testAResultExpiresAfterSixtySeconds() {
        // Catches: the 60 s bound (mutant: none) — an ancient transcript would be typed
        // into whatever field the owner has focused an hour later.
        var results = BridgeResults()
        results.publish("hello", at: now)
        XCTAssertNotNil(results.pending(at: now + BridgeTiming.resultLifetime), "exactly 60 s is still within")
        XCTAssertNil(results.pending(at: now + BridgeTiming.resultLifetime + 0.01))

        // Once expired it does not come back even if asked again at a "current" time.
        XCTAssertNil(results.pending(at: now))
    }

    func testAWhitespaceOnlyTranscriptIsNotPublished() {
        // Catches: publishing empty text, which the keyboard would type as nothing but
        // still ack — a pointless round trip and a cancelled newer take.
        var results = BridgeResults()
        results.publish("   \n ", at: now)
        XCTAssertNil(results.pending(at: now))
    }

    func testDroppingAResult() {
        // Catches: `clear()` not clearing (dictating from the main screen would leave the
        // old transcript to be typed into the keyboard's field).
        var results = BridgeResults()
        results.publish("x", at: now)
        results.clear()
        XCTAssertNil(results.pending(at: now))
    }

    // MARK: The state the bridge serves

    func testTheServedStateRoundTripsThroughTheKeyboardDecoder() {
        // Catches: the bridge publishing a shape the keyboard cannot read (the two
        // sides of the wire met only in a document until this test).
        let state = BridgeState(
            heartbeat: now,
            phase: .recording,
            level: 0.3,
            seconds: 2,
            result: BridgeResult(id: "r1", text: "hi"),
            message: nil,
            micOpenFor: 12
        )
        let json = state.jsonString()
        XCTAssertEqual(BridgeState.decode(Data(json.utf8)), state)
        XCTAssertTrue(json.contains(#""result":{"id":"r1","text":"hi"}"#), json)
        XCTAssertTrue(json.contains(#""message":null"#), json)
    }
}
