import XCTest
@testable import WhisperApp

final class STTComparisonHistoryTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("comparisons.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAppendPersistsNewestRecordsAndCapsHistory() {
        let store = STTComparisonStore(fileURL: fileURL, maxRecords: 2)

        store.append(makeRecord(primaryText: "one", comparisonText: "หนึ่ง"))
        store.append(makeRecord(primaryText: "two", comparisonText: "สอง"))
        store.append(makeRecord(primaryText: "three", comparisonText: "สาม"))

        XCTAssertEqual(store.records.map(\.primaryText), ["three", "two"])

        let reloaded = STTComparisonStore(fileURL: fileURL, maxRecords: 2)
        XCTAssertEqual(reloaded.records.map(\.primaryText), ["three", "two"])
    }

    func testClearRemovesPersistedHistory() {
        let store = STTComparisonStore(fileURL: fileURL, maxRecords: 2)
        store.append(makeRecord(primaryText: "one", comparisonText: "หนึ่ง"))

        store.clear()

        XCTAssertTrue(store.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    private func makeRecord(primaryText: String, comparisonText: String) -> STTComparisonRecord {
        STTComparisonRecord(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            primaryProvider: "Groq (Whisper)",
            primaryModel: "whisper-large-v3",
            primaryText: primaryText,
            comparisonProvider: "Gemini Audio",
            comparisonModel: "gemini-3.5-flash",
            comparisonText: comparisonText
        )
    }
}
