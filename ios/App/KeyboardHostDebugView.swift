#if DEBUG
import SwiftUI

/// `-keyboard-host`: one focused `TextField`, so the keyboard appears and the whole
/// loop can be driven without tapping into a host app (brief 11).
///
/// Replaces the spike's `KeyboardSpikeView` (`-keyboard-spike`) and its `-mic-probe`,
/// which are gone. The text the keyboard types lands in `text` — the check that
/// `insertText` works from the keyboard extension.
struct KeyboardHostDebugView: View {
    @State private var text = ""
    @FocusState private var focused: Bool

    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("-keyboard-host")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard host")
                .font(.headline)
            TextField("Type here", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            Spacer()
        }
        .padding()
        .onAppear { focused = true }
    }
}
#endif
