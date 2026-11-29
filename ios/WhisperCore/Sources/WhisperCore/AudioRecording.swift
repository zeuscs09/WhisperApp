import Foundation

/// The recorder the controller drives (the app supplies an `AVAudioEngine`
/// implementation; tests supply a fake). No audio types leak into the core.
@MainActor
public protocol AudioRecording: AnyObject {
    /// Opens the microphone. Returns `false` when permission is missing or the
    /// device is busy.
    func start() -> Bool

    /// Closes the microphone and returns everything captured, 16 kHz mono PCM16.
    func stop() -> [Int16]

    /// Current input level, 0…1.
    var level: Float { get }

    /// Seconds recorded in the current take.
    var elapsed: TimeInterval { get }

    /// Capture cap in seconds (120 on both platforms). The controller stops and
    /// transcribes by itself when it is reached.
    var maxDuration: TimeInterval { get }
}

/// Where a finished transcript goes. v1 has no cursor, so this is the clipboard.
@MainActor
public protocol ClipboardSink {
    func copy(_ text: String)
}
