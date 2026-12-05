#if DEBUG
import AVFoundation
import SwiftUI

/// SPIKE host (lead, 5 Dec): `-keyboard-spike` shows one focused text field so the
/// keyboard extension appears without a tap. Throwaway.
struct KeyboardSpikeView: View {
    @State private var text = ""
    @FocusState private var focused: Bool

    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-keyboard-spike") }

    /// Control for the keyboard result: the same 3 s AVAudioRecorder take, in the app.
    private func probe() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe.wav")
            let rec = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            ])
            rec.isMeteringEnabled = true
            rec.record()
            var peak: Float = -160
            let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                rec.updateMeters(); peak = max(peak, rec.peakPower(forChannel: 0))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                timer.invalidate(); rec.stop()
                text = "[probe app peak=\(Int(peak))dB]"
                print("SPIKE \(text)")
            }
        } catch { text = "[probe ERR \(error)]" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard spike").font(.headline)
            TextField("Type here", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            Spacer()
        }
        .padding()
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-mic-probe") { probe() } else { focused = true }
        }
    }
}
#endif
