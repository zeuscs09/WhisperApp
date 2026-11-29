import Foundation
@testable import WhisperCore

/// Records every request and answers with a canned response (or throws).
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Call {
        let url: URL
        let headers: [String: String]
        let body: Data
        let connectTimeout: TimeInterval
        let readTimeout: TimeInterval
    }

    private let lock = NSLock()
    private var calls: [Call] = []
    private let response: HTTPResponse?
    private let error: Error?

    init(response: HTTPResponse? = nil, error: Error? = nil) {
        self.response = response
        self.error = error
    }

    var recordedCalls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    var callCount: Int { recordedCalls.count }

    func post(
        url: URL,
        headers: [String: String],
        body: Data,
        connectTimeout: TimeInterval,
        readTimeout: TimeInterval
    ) async throws -> HTTPResponse {
        lock.lock()
        calls.append(Call(
            url: url,
            headers: headers,
            body: body,
            connectTimeout: connectTimeout,
            readTimeout: readTimeout
        ))
        lock.unlock()

        if let error { throw error }
        return response ?? HTTPResponse(code: 500, body: Data())
    }
}

extension HTTPResponse {
    init(code: Int, text: String) {
        self.init(code: code, body: Data(text.utf8))
    }
}

/// The exact body the owner hit on the Mac (2 Nov): a 403 that must map to `quota`.
let realGeminiBillingBody = """
{"error":{"code":403,"message":"There are issues with your billing account, please resolve / pay your outstanding balance for project: projects/1","status":"PERMISSION_DENIED"}}
"""
