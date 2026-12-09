import AVFoundation
import Foundation
import Network

/// SPIKE 2: the app keeps the mic open in the background (audio background mode) after the
/// keyboard bounced to it, writes a heartbeat + mic peak, and answers each keyboard "request"
/// with a result through the App Group. Throwaway.
@MainActor
final class SpikeSession {
    static let shared = SpikeSession()
    private var engine: AVAudioEngine?
    private var timer: Timer?
    private var started = Date()
    nonisolated(unsafe) private var peak: Float = 0
    nonisolated(unsafe) private var frames = 0
    private var served = 0
    private var listener: NWListener?
    nonisolated(unsafe) private var state: [String: Any] = [:]
    nonisolated(unsafe) private var requestPending = false

    func start() {
        startServer()
        guard engine == nil else { return }
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
            try s.setActive(true)
        } catch { note("session ERR \((error as NSError).code)"); return }
        let e = AVAudioEngine()
        let input = e.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            var m: Float = 0
            let n = Int(buf.frameLength)
            if let ch = buf.floatChannelData?[0] {
                for i in 0..<n { m = max(m, abs(ch[i])) }
            } else if let ch = buf.int16ChannelData?[0] {
                for i in 0..<n { m = max(m, abs(Float(ch[i])) / 32768) }
            }
            self?.peak = max(self?.peak ?? 0, m)
            self?.frames += n
        }
        do { try e.start() } catch { note("engine ERR \((error as NSError).code)"); return }
        engine = e
        started = Date()
        let t = Timer(timeInterval: 1, repeats: true) { _ in Task { @MainActor in SpikeSession.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        note("mic open")
    }

    private func tick() {
        let age = Int(Date().timeIntervalSince(started))
        state["heartbeat"] = Date().timeIntervalSince1970
        state["age"] = age
        state["frames"] = frames
        state["fmt"] = engine.map { "\(Int($0.inputNode.outputFormat(forBus: 0).sampleRate))Hz ch\($0.inputNode.outputFormat(forBus: 0).channelCount)" } ?? "-"
        state["peakDb"] = Int(20 * log10(max(peak, 0.000_001)))
        peak = 0
        if requestPending {
            requestPending = false
            served += 1
            state["result"] = ["id": UUID().uuidString,
                               "text": "ทดสอบจากแอป #\(served) (mic เปิดมา \(age) วิ) "]
        }
        if age >= 600 { stop() }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        try? AVAudioSession.sharedInstance().setActive(false)
        note("stopped")
    }

    private func note(_ s: String) { state["note"] = s }

    private func startServer() {
        guard listener == nil else { return }
        guard let l = try? NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: SpikeShared.port)!) else {
            note("listener ERR"); return
        }
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .global())
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                let head = String(data: data ?? Data(), encoding: .utf8) ?? ""
                if head.contains("GET /request") { self?.requestPending = true }
                let body = (try? JSONSerialization.data(withJSONObject: self?.state ?? [:])) ?? Data()
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(resp.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        l.start(queue: .global())
        listener = l
    }
}
