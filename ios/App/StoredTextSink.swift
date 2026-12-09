import Foundation
import WhisperCore

/// The app's "clipboard" for the keyboard flow (brief 11).
///
/// `DictationController` hands every finished transcript to a `ClipboardSink`; when the
/// keyboard is driving, that sink must **not** touch `UIPasteboard` (the keyboard types
/// the text into the host field, and a pasteboard write would overwrite whatever the
/// owner had copied). It stores the text instead and hands it to `onTranscript`, which
/// is where `KeyboardBridge` turns it into a `BridgeResult`.
@MainActor
final class StoredTextSink: ClipboardSink {
    /// Called on the main actor with the final text of a take. Returns `true` when the
    /// text was kept; `false` drops it (the take was abandoned before it landed).
    private let onTranscript: (String) -> Bool

    init(onTranscript: @escaping (String) -> Bool) {
        self.onTranscript = onTranscript
    }

    func copy(_ text: String) {
        _ = onTranscript(text)
    }
}
