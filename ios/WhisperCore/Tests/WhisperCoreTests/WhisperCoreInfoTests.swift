import XCTest
@testable import WhisperCore

final class WhisperCoreInfoTests: XCTestCase {
    func testVersionIsSet() {
        XCTAssertFalse(WhisperCoreInfo.version.isEmpty)
    }
}
