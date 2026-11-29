import Foundation
import os
import UIKit
import WhisperCore

#if DEBUG
/// DEBUG-only recorder that plays a WAV file instead of the microphone, so the lead can
/// drive a whole dictation in the Simulator without speaking.
///
/// Enabled by the launch argument `-fake-recorder <path>`. The file must be 16 kHz mono
/// PCM16 (what `sox`/`afconvert` produce for dictation test material); the 44-byte RIFF
/// header is stripped and the rest returned from `stop()`.
///
/// Timing is real: `elapsed` comes from the system clock, so the 0.3 s rule and the
/// 120 s cap behave exactly as they do with a live microphone.
///
/// `@MainActor` like the real recorder, and its state sits behind the same lock.
@MainActor
final class FakeWavRecorder: AudioRecording {
    static let launchArgument = "-fake-recorder"

    private struct State {
        var samples: [Int16] = []
        var startedAt: TimeInterval = 0
        var isRecording = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let levelProvider: @Sendable (TimeInterval) -> Float

    /// - Parameter level: a deterministic, moving level so the waveform visibly animates
    ///   (0.15…0.85, one full sweep every ~1.2 s).
    init(path: String, level: @escaping @Sendable (TimeInterval) -> Float = { FakeWavRecorder.movingLevel($0) }) {
        let samples = Self.loadSamples(path: path)
        self.levelProvider = level
        state.withLock { $0.samples = samples }
    }

    /// Reads `-fake-recorder <path>` from the launch arguments, if present.
    static func fromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> FakeWavRecorder? {
        guard let flagIndex = arguments.firstIndex(of: launchArgument) else { return nil }
        let pathIndex = arguments.index(after: flagIndex)
        guard pathIndex < arguments.endIndex else { return nil }
        let path = arguments[pathIndex]
        guard FileManager.default.fileExists(atPath: path) else {
            // Loud in the log, silent to the user: the lead sees it, the owner never can
            // (DEBUG only), and the recorder then simply has nothing to return.
            NSLog("[Whisper] %@ %@ not found; the fake recorder will be silent", launchArgument, path)
            return nil
        }
        return FakeWavRecorder(path: path)
    }

    // MARK: AudioRecording

    func start() -> Bool {
        state.withLock { state in
            guard !state.isRecording else { return false }
            state.startedAt = ProcessInfo.processInfo.systemUptime
            state.isRecording = true
            return true
        }
    }

    func stop() -> [Int16] {
        state.withLock { state in
            state.isRecording = false
            return state.samples
        }
    }

    var level: Float {
        state.withLock { state in
            guard state.isRecording else { return 0 }
            let now = ProcessInfo.processInfo.systemUptime
            return min(max(levelProvider(now - state.startedAt), 0), 1)
        }
    }

    var elapsed: TimeInterval {
        state.withLock { state in
            guard state.isRecording else { return 0 }
            return max(0, ProcessInfo.processInfo.systemUptime - state.startedAt)
        }
    }

    var maxDuration: TimeInterval {
        120
    }

    // MARK: Helpers

    /// A smooth sweep between 0.15 and 0.85 — enough for the ring and the waveform to
    /// move, never 0 (which would look like a dead microphone) nor 1.
    nonisolated static func movingLevel(_ elapsed: TimeInterval) -> Float {
        // `sin` comes from Foundation (which re-exports the Darwin math functions).
        let sweep = (sin(elapsed * 5.2) + 1) / 2
        return Float(0.15 + 0.7 * sweep)
    }

    /// Reads a WAV file and returns its PCM16 samples, skipping a 44-byte RIFF header.
    /// Anything it cannot read yields an empty take, which the core reports as
    /// "no speech heard" — the same outcome as a silent take.
    static func loadSamples(path: String) -> [Int16] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let headerSize = 44
        guard data.count > headerSize else { return [] }
        let pcm = data.subdata(in: headerSize..<data.count)
        let count = pcm.count / 2
        guard count > 0 else { return [] }

        return pcm.withUnsafeBytes { raw -> [Int16] in
            var samples = [Int16]()
            samples.reserveCapacity(count)
            for index in 0..<count {
                let low = UInt16(raw[index * 2])
                let high = UInt16(raw[index * 2 + 1]) << 8
                samples.append(Int16(bitPattern: low | high))
            }
            return samples
        }
    }
}
#endif
