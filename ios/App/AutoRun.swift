#if DEBUG
import Foundation

/// `-autorun <seconds>`: start a take when the main screen appears and stop it after
/// that many seconds, so a simulator run can produce a real transcript with no human.
///
/// DEBUG only. It does nothing unless the launch argument is present, so release builds
/// have no path to it at all and normal simulator runs are unaffected.
@MainActor
enum AutoRun {
    static let launchArgument = "-autorun"

    /// Reads `-autorun <seconds>`; `nil` when absent or unparseable.
    static func secondsFromLaunchArguments(
        _ arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> TimeInterval? {
        guard let flagIndex = arguments.firstIndex(of: launchArgument) else { return nil }
        let valueIndex = arguments.index(after: flagIndex)
        guard valueIndex < arguments.endIndex,
              let seconds = TimeInterval(arguments[valueIndex]),
              seconds > 0 else {
            return nil
        }
        return seconds
    }

    /// Called once from `MainView.onAppear`. The take is started after a short beat so
    /// the first frame is on screen (the mic button animates, the level ring moves) —
    /// a screenshot taken by the lead then shows the real UI, not a blank launch.
    static func scheduleIfRequested(model: AppModel) {
        guard let seconds = secondsFromLaunchArguments() else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            model.toggleRecording()

            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            // Only stop if the take is still open: the cap may have ended it already.
            if model.isRecording {
                model.toggleRecording()
            }
        }
    }
}
#endif
