import SwiftUI
import WhisperCore

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "mic.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(Color(red: 0.80, green: 0.44, blue: 0.30))
            Text("Whisper")
                .font(.largeTitle.bold())
            Text("core \(WhisperCoreInfo.version)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
