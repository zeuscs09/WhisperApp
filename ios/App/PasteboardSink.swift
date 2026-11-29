import Foundation
import UIKit
import WhisperCore

/// The app's `ClipboardSink`: v1 has no cursor, so every finished transcript goes to
/// the general pasteboard.
///
/// `onCopied` hands the text back to `AppModel` (which publishes `lastResult`) so the
/// UI shows exactly what landed on the pasteboard.
@MainActor
final class PasteboardSink: ClipboardSink {
    private let pasteboard: UIPasteboard
    private let onCopied: (String) -> Void

    init(pasteboard: UIPasteboard = .general, onCopied: @escaping (String) -> Void) {
        self.pasteboard = pasteboard
        self.onCopied = onCopied
    }

    func copy(_ text: String) {
        pasteboard.string = text
        onCopied(text)
    }
}
