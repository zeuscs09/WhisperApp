import AVFoundation
import Foundation
import os
import WhisperCore

/// The recorder for the keyboard flow (brief 11): the microphone stays **open** between
/// takes, because a keyboard extension cannot record and the app must be ready the
/// moment the keyboard says "go" — closing and reopening the engine on every tap would
/// cost a second and a permission re-activation each time.
///
/// Shape:
/// - `openMic()` starts the `AVAudioEngine` (`.playAndRecord` + `mixWithOthers`, the
///   background-audio mode the lead proved keeps the app alive) and the input tap runs
///   continuously, converting to 16 kHz mono `Int16` — the same code as
///   `AudioEngineRecorder`, including the RMS level and the 120 s cap.
/// - `start()` clears the collected samples and begins collecting (samples captured
///   while idle are dropped, not replayed).
/// - `stop()` returns everything collected since `start()`; the engine keeps running.
/// - `closeMic()` stops the engine, removes the tap and deactivates the session. The
///   bridge calls it after `BridgeTiming.micIdleTimeout` with no take, so an idle app
///   does not hold the microphone (and its orange dot) forever.
///
/// It conforms to `AudioRecording`, so `DictationController` drives it unchanged: for
/// the controller, `start()`/`stop()` mean exactly what they did on the main screen.
///
/// Isolation: `AVAudioSession`/`AVAudioEngine`/`AVAudioConverter` are main-actor types,
/// so the type is `@MainActor` (as `AudioEngineRecorder` is). The tap callback runs on
/// the audio thread and only touches the `OSAllocatedUnfairLock` plus the file-private
/// `RecorderFormat` constants — no actor hop, no object allocation.
@MainActor
final class WarmRecorder: AudioRecording {

    private struct Buffers {
        var samples: [Int16] = []
        var level: Float = 0
        var startedAt: TimeInterval = 0
        var isRecording = false
        var micOpenedAt: TimeInterval = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Buffers())
    private let engine = AVAudioEngine()
    private var isTapInstalled = false
    private var converter: AVAudioConverter?

    /// Why the last `openMic()` failed (shown on the calm screen so a failure is
    /// diagnosable on the device without a debugger). `nil` after a success.
    private(set) var lastOpenError: String?
    /// The owner wants the mic warm: set by `openMic()`, cleared by `closeMic()`. The
    /// interruption/config observers reopen the engine only while this is true.
    private var wantsOpen = false
    private var observers: [NSObjectProtocol] = []

    // MARK: Mic lifetime

    private func installObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // A call, Siri or another app took the session: iOS stops the engine and never
        // restarts it. Reopen when the interruption ends, or when the route changes.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor in
                guard let self, self.wantsOpen, type == .ended else { return }
                self.reopenAfterSystemStop()
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.wantsOpen else { return }
                self.reopenAfterSystemStop()
            }
        })
    }

    private func reopenAfterSystemStop() {
        guard !engine.isRunning else { return }
        removeTapIfNeeded()
        converter = nil
        _ = openMic()
    }

    /// Opens the engine. Safe to call when already open (it then just reports success).
    /// Returns `false` when the session or the engine refuses to start — the caller
    /// then shows a message instead of pretending the mic is warm.
    @discardableResult
    func openMic() -> Bool {
        wantsOpen = true
        installObserversIfNeeded()
        if isTapInstalled, engine.isRunning { lastOpenError = nil; return true }
        // Never start on top of a half-open engine left by an earlier failure.
        if !engine.isRunning { removeTapIfNeeded(); engine.reset() }

        let session = AVAudioSession.sharedInstance()
        do {
            // `.playAndRecord` + `.mixWithOthers`: keeps other audio playing and is the
            // combination that survived the app going to the background (lead, 9 Dec).
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true, options: [])
        } catch {
            lastOpenError = "session: \(error.localizedDescription)"
            return false
        }

        guard let target = RecorderFormat.target else {
            deactivateSession()
            return false
        }

        let input = engine.inputNode
        let tapFormat = input.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0 else {
            lastOpenError = "input format: sample rate 0"
            deactivateSession()
            return false
        }
        converter = AVAudioConverter(from: tapFormat, to: target)

        // A previous stop may have left the node alone; never install twice.
        removeTapIfNeeded()
        input.installTap(onBus: 0, bufferSize: 1_024, format: tapFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.consume(buffer)
        }
        isTapInstalled = true

        state.withLock { buffers in
            buffers.micOpenedAt = ProcessInfo.processInfo.systemUptime
        }

        do {
            engine.prepare()
            try engine.start()
            lastOpenError = nil
            return true
        } catch {
            lastOpenError = "engine: \(error.localizedDescription)"
            engine.stop()
            engine.reset()
            removeTapIfNeeded()
            converter = nil
            deactivateSession()
            return false
        }
    }

    /// Closes the engine and releases the session. Any take in progress is discarded
    /// (`stop()` after this returns an empty array, which the controller drops).
    func closeMic() {
        wantsOpen = false
        removeTapIfNeeded()
        if engine.isRunning {
            engine.stop()
        }
        converter = nil
        deactivateSession()
        state.withLock { buffers in
            buffers.isRecording = false
            buffers.samples.removeAll(keepingCapacity: false)
            buffers.level = 0
        }
    }

    /// True while the engine runs (the mic is warm).
    var isMicOpen: Bool { engine.isRunning }

    /// Seconds the mic has been open; `0` when closed.
    var micOpenFor: TimeInterval {
        let openedAt = state.withLock { $0.micOpenedAt }
        guard openedAt > 0, isMicOpen else { return 0 }
        return max(0, ProcessInfo.processInfo.systemUptime - openedAt)
    }

    // MARK: AudioRecording

    /// Begins a take. Opens the mic first if it was closed. Returns `false` when the
    /// engine refuses or a take is already running (the controller's own busy guard
    /// normally prevents the latter).
    func start() -> Bool {
        let alreadyRecording = state.withLock { $0.isRecording }
        guard !alreadyRecording else { return false }
        guard openMic() else { return false }

        state.withLock { buffers in
            buffers.samples.removeAll(keepingCapacity: true)
            buffers.samples.reserveCapacity(Int(RecorderFormat.maxDurationSeconds * RecorderFormat.sampleRate))
            buffers.level = 0
            buffers.startedAt = ProcessInfo.processInfo.systemUptime
            buffers.isRecording = true
        }
        return true
    }

    /// Ends the take and returns what it captured (16 kHz mono PCM16). The engine keeps
    /// running so the next take starts instantly.
    func stop() -> [Int16] {
        state.withLock { buffers -> [Int16] in
            buffers.isRecording = false
            let copy = buffers.samples
            buffers.samples.removeAll(keepingCapacity: false)
            buffers.level = 0
            return copy
        }
    }

    var level: Float {
        state.withLock { $0.level }
    }

    var elapsed: TimeInterval {
        state.withLock { buffers in
            guard buffers.isRecording else { return 0 }
            return max(0, ProcessInfo.processInfo.systemUptime - buffers.startedAt)
        }
    }

    var maxDuration: TimeInterval {
        RecorderFormat.maxDurationSeconds
    }

    // MARK: Audio thread

    /// Converts one tap buffer to 16 kHz mono and appends it while a take is running.
    /// Runs on the audio thread: no actor hops, only the lock and plain values.
    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let converter,
              let target = RecorderFormat.target,
              buffer.frameLength > 0 else { return }

        let ratio = RecorderFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            return
        }

        var delivered = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if delivered {
                outStatus.pointee = .noDataNow
                return nil
            }
            delivered = true
            outStatus.pointee = .haveData
            return buffer
        }

        switch status {
        case .haveData, .inputRanDry:
            break
        case .endOfStream, .error:
            return
        @unknown default:
            return
        }

        guard let channels = output.int16ChannelData,
              output.frameLength > 0 else { return }
        let channel = channels[0]
        let count = Int(output.frameLength)
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        // Same rule as `AudioEngineRecorder` (Android brief 02): RMS / 6000, clamped.
        let level = AudioEngineRecorder.rmsLevel(channel, count: count)

        state.withLock { buffers in
            // The level is live even while idle, so the keyboard's ring can answer a
            // `/state` poll in the same second recording begins.
            buffers.level = level
            guard buffers.isRecording else { return }
            let room = Int(RecorderFormat.maxDurationSeconds * RecorderFormat.sampleRate) - buffers.samples.count
            guard room > 0 else { return }
            buffers.samples.append(contentsOf: samples.prefix(room))
        }
    }

    // MARK: Teardown

    private func removeTapIfNeeded() {
        guard isTapInstalled else { return }
        engine.inputNode.removeTap(onBus: 0)
        isTapInstalled = false
    }

    private func deactivateSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            // Another audio client still holds the session; the next openMic() retries.
        }
    }
}
