import AppKit
import SwiftUI

struct STTComparisonView: View {
    @ObservedObject var store: STTComparisonStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("STT Comparisons", systemImage: "arrow.left.arrow.right")
                    .font(.title3).bold()
                Spacer()
                Button {
                    store.clear()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Clear comparison history")
                .disabled(store.records.isEmpty)
            }

            if store.records.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.badge.magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundColor(.secondary)
                    Text("No comparisons yet")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.records) { record in
                            comparisonRow(record)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
        .frame(width: 760, height: 520)
    }

    private func comparisonRow(_ record: STTComparisonRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(record.timestamp.formatted(date: .abbreviated, time: .standard))
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(alignment: .top, spacing: 12) {
                transcriptColumn(
                    provider: record.primaryProvider,
                    model: record.primaryModel,
                    text: record.primaryText
                )

                Divider()

                transcriptColumn(
                    provider: record.comparisonProvider,
                    model: record.comparisonModel,
                    text: record.comparisonText
                )
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private func transcriptColumn(provider: String, model: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider).font(.headline)
                    Text(model).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy transcript")
                .frame(width: 28, height: 28)
            }

            Text(text)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
