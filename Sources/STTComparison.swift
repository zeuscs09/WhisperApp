import Combine
import Foundation

struct STTComparisonRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let primaryProvider: String
    let primaryModel: String
    let primaryText: String
    let comparisonProvider: String
    let comparisonModel: String
    let comparisonText: String

    init(
        id: UUID = UUID(),
        timestamp: Date,
        primaryProvider: String,
        primaryModel: String,
        primaryText: String,
        comparisonProvider: String,
        comparisonModel: String,
        comparisonText: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.primaryProvider = primaryProvider
        self.primaryModel = primaryModel
        self.primaryText = primaryText
        self.comparisonProvider = comparisonProvider
        self.comparisonModel = comparisonModel
        self.comparisonText = comparisonText
    }
}

final class STTComparisonStore: ObservableObject {
    static let shared = STTComparisonStore(
        fileURL: URL(fileURLWithPath: KeyStore.dir).appendingPathComponent("stt-comparisons.json"),
        maxRecords: 50
    )

    @Published private(set) var records: [STTComparisonRecord]

    private let fileURL: URL
    private let maxRecords: Int

    init(fileURL: URL, maxRecords: Int) {
        self.fileURL = fileURL
        self.maxRecords = max(1, maxRecords)
        self.records = Self.load(from: fileURL)
    }

    func append(_ record: STTComparisonRecord) {
        records.insert(record, at: 0)
        if records.count > maxRecords {
            records.removeLast(records.count - maxRecords)
        }
        persist()
    }

    func clear() {
        records.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static func load(from fileURL: URL) -> [STTComparisonRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([STTComparisonRecord].self, from: data)) ?? []
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }
}
