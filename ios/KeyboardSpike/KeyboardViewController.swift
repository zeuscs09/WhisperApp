import AVFoundation
import os
import UIKit

/// SPIKE (lead, 5 Dec): can a custom keyboard extension on iOS 27 record the microphone
/// and reach the network, and can it insert text into the host field?
/// On appear it records 3 s, measures the peak level, makes one HTTPS request, then
/// inserts a one-line report into the text field. Throwaway code, not v2.
final class KeyboardViewController: UIInputViewController {
    private let log = Logger(subsystem: "com.game.whisper.keyboard", category: "spike")
    private let status = UILabel()
    private var recorder: AVAudioRecorder?
    private var peak: Float = -160
    private var ran = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1)
        status.numberOfLines = 0
        status.font = .systemFont(ofSize: 13)
        status.text = "Whisper keyboard spike"
        status.translatesAutoresizingMaskIntoConstraints = false

        let mic = UIButton(type: .system)
        mic.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        mic.addTarget(self, action: #selector(runSpike), for: .touchUpInside)
        mic.translatesAutoresizingMaskIntoConstraints = false

        let globe = UIButton(type: .system)
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(status)
        view.addSubview(mic)
        view.addSubview(globe)
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 220),
            status.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            mic.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            mic.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 20),
            mic.widthAnchor.constraint(equalToConstant: 88),
            mic.heightAnchor.constraint(equalToConstant: 88),
            globe.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            globe.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        log.notice("SPIKE appear fullAccess=\(self.hasFullAccess, privacy: .public)")
        guard !ran else { return }
        ran = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.runSpike() }
    }

    @objc private func runSpike() {
        var parts: [String] = ["fullAccess=\(hasFullAccess)"]
        parts.append("perm=\(Self.permissionName())")
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            parts.append("session=ok")
        } catch {
            parts.append("session=ERR(\((error as NSError).code))")
            finish(parts, recorded: false)
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spike.wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ]
        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.prepareToRecord()
            let started = rec.record()
            parts.append("record=\(started)")
            recorder = rec
            if !started { parts.append(engineProbe()) }
        } catch {
            parts.append("recorder=ERR(\((error as NSError).code))")
            finish(parts, recorded: false)
            return
        }
        status.text = "recording 3 s…"
        peak = -160
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let rec = self.recorder else { return }
            rec.updateMeters()
            self.peak = max(self.peak, rec.peakPower(forChannel: 0))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            timer.invalidate()
            self.recorder?.stop()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
            parts.append("peak=\(Int(self.peak))dB bytes=\(bytes)")
            try? session.setActive(false)
            self.finish(parts, recorded: true)
        }
    }

    private func finish(_ parts: [String], recorded: Bool) {
        var parts = parts
        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/models")!)
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { _, resp, err in
            if let http = resp as? HTTPURLResponse {
                parts.append("net=HTTP\(http.statusCode)")
            } else {
                parts.append("net=ERR(\((err as NSError?)?.code ?? 0))")
            }
            DispatchQueue.main.async {
                let line = "[spike " + parts.joined(separator: " ") + "]"
                self.log.notice("SPIKE \(line, privacy: .public)")
                self.status.text = line
                self.textDocumentProxy.insertText(line)
            }
        }.resume()
    }

    /// Second method: AVAudioEngine input tap, with the error code if it fails.
    private func engineProbe() -> String {
        let engine = AVAudioEngine()
        var frames = 0
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in frames += Int(buf.frameLength) }
        do {
            try engine.start()
            Thread.sleep(forTimeInterval: 0.5)
            let n = frames
            engine.stop()
            input.removeTap(onBus: 0)
            return "engine=ok frames=\(n) sr=\(Int(format.sampleRate))"
        } catch {
            return "engine=ERR(\((error as NSError).code))"
        }
    }

    private static func permissionName() -> String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        case .undetermined: return "undetermined"
        @unknown default: return "unknown"
        }
    }
}
