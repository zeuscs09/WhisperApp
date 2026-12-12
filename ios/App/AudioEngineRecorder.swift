import AVFoundation
import Foundation
import os
import WhisperCore

/// The real recorder: `AVAudioEngine` input tap → 16 kHz mono `Int16` in memory.
///
/// Tap callbacks run on a real-time audio thread, so the sample buffer, the level and
/// the start time live behind one `OSAllocatedUnfairLock` and are only ever touched
/// through `withLock`. The public API is `@MainActor` (the core requires it); nothing
/// crosses the lock boundary as anything but plain values.
///
/// Failure philosophy: `start()` reports `false` when the session or the engine will
/// not start, and every other audio call that can fail does so quietly — a recorder
/// problem must surface as "microphone is busy", never as a crash mid-dictation.
///
/// `@MainActor` as a whole: `AVAudioSession`, `AVAudioEngine` and the converter are
/// main-actor types (the compiler warns if they are stored in a `nonisolated` class),
/// so the type — and therefore its private storage — belongs to the main actor. The tap
/// callback does not hop actors: it reads the file-private `RecorderFormat` namespace,
/// locks `state` (an `OSAllocatedUnfairLock`) and copies the samples before releasing
/// the lock. See the caveat in NOTES.md ("audio tap and the main actor").
@MainActor
final class AudioEngineRecorder: AudioRecording {

    private struct Buffers {
        var samples: [Int16] = []
        var level: Float = 0
        var startedAt: TimeInterval = 0
        var isRecording = false
    }

    private let state = OSAllocatedUnfairLock(initialState: Buffers())
    private let engine = AVAudioEngine()
    private var isTapInstalled = false
    private var converter: AVAudioConverter?

    // MARK: AudioRecording

    func start() -> Bool {
        guard !state.withLock({ $0.isRecording }) else { return false }

        // A failed earlier start can leave the engine half open and holding the mic
        // (the orange dot stays on): always begin from a clean, stopped engine.
        removeTapIfNeeded()
        engine.stop()
        engine.reset()

        let session = AVAudioSession.sharedInstance()
        do {
            // `.playAndRecord` + `.mixWithOthers` (as `WarmRecorder`): plain `.record` is
            // refused ('!int') while another app holds audio on the iPad.
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true, options: [])
        } catch {
            return false
        }

        state.withLock { buffers in
            buffers.samples.removeAll(keepingCapacity: true)
            buffers.samples.reserveCapacity(Int(RecorderFormat.maxDurationSeconds * RecorderFormat.sampleRate))
            buffers.level = 0
            buffers.startedAt = ProcessInfo.processInfo.systemUptime
            buffers.isRecording = true
        }

        let input = engine.inputNode
        // The tap format must be the node's own output format; a mismatch throws.
        let tapFormat = input.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0, let target = RecorderFormat.target else {
            resetBuffers()
            deactivateSession()
            return false
        }
        converter = AVAudioConverter(from: tapFormat, to: target)

        input.installTap(onBus: 0, bufferSize: 1_024, format: tapFormat) { [weak self] buffer, _ in
            // Audio thread: no allocation of objects, no actor hops.
            guard let self else { return }
            self.consume(buffer)
        }
        isTapInstalled = true

        do {
            engine.prepare()
            try engine.start()
            return true
        } catch {
            removeTapIfNeeded()
            engine.stop()
            engine.reset()
            resetBuffers()
            deactivateSession()
            return false
        }
    }

    func stop() -> [Int16] {
        removeTapIfNeeded()
        if engine.isRunning {
            engine.stop()
        }
        deactivateSession()
        converter = nil

        let samples = state.withLock { buffers -> [Int16] in
            buffers.isRecording = false
            let copy = buffers.samples
            buffers.samples.removeAll(keepingCapacity: false)
            buffers.level = 0
            return copy
        }
        return samples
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

    /// Converts one tap buffer to 16 kHz mono and appends it. Runs on the audio thread.
    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let converter,
              let target = RecorderFormat.target,
              buffer.frameLength > 0 else { return }

        // Leave room for the converter's rounding: ask for a little more than the
        // ratio suggests, then trim to what was actually written.
        let ratio = RecorderFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32

        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            return
        }

        var delivered = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            // Exactly one input buffer per call; the tap delivers a complete buffer.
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

        // Copy out of the audio buffer first: `withLock` takes a `@Sendable` closure,
        // and a raw pointer may not cross that boundary.
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        let level = AudioEngineRecorder.rmsLevel(channel, count: count)

        state.withLock { buffers in
            guard buffers.isRecording else { return }
            // The engine should stop long before this, but never let a stuck tap grow
            // the buffer without bound.
            let room = Int(RecorderFormat.maxDurationSeconds * RecorderFormat.sampleRate) - buffers.samples.count
            guard room > 0 else { return }
            buffers.samples.append(contentsOf: samples.prefix(room))
            buffers.level = level
        }
    }

    /// RMS over the buffer, normalised and clamped to 0…1 (same rule as Android).
    /// `nonisolated` because the audio thread calls it, not the main actor. Also used by
    /// `WarmRecorder` (brief 11), so the warm mic's level ring matches the main screen's.
    nonisolated static func rmsLevel(_ samples: UnsafePointer<Int16>, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var sum: Double = 0
        for index in 0..<count {
            let value = Double(samples[index]) / 32_768
            sum += value * value
        }
        let rms = (sum / Double(count)).squareRoot() * 32_768
        return Float(min(max(rms / Double(RecorderFormat.levelNormaliser), 0), 1))
    }

    // MARK: Teardown

    private func removeTapIfNeeded() {
        guard isTapInstalled else { return }
        engine.inputNode.removeTap(onBus: 0)
        isTapInstalled = false
    }

    private func resetBuffers() {
        state.withLock { buffers in
            buffers.isRecording = false
            buffers.samples.removeAll(keepingCapacity: false)
            buffers.level = 0
        }
    }

    private func deactivateSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            // Someone else still holds the input, or the session was never active:
            // nothing to report, and the next start() re-activates it anyway.
        }
    }
}

/// The audio constants, as a plain `enum` namespace outside the class.
///
/// They are deliberately not `static` members of `AudioEngineRecorder`: state on a
/// `@MainActor` type is main-actor isolated, which the audio thread and the tap's
/// `@Sendable` callback must not read.
enum RecorderFormat {
    /// 16 kHz mono, the format both providers are happiest with and the format
    /// `WavEncoder` writes.
    static let sampleRate: Double = 16_000

    static let target = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: true
    )

    /// Android's RMS normaliser (brief 02): a normal speaking voice peaks around 6000.
    static let levelNormaliser: Float = 6_000

    /// The capture cap shared with the core (120 s).
    static let maxDurationSeconds: TimeInterval = 120
}
