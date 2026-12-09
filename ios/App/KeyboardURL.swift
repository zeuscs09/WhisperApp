import Foundation

/// The URL scheme that lets the keyboard open the app (brief 11).
///
/// A keyboard extension has no `extensionContext.open`, and the old `openURL:` is a
/// no-op on modern iOS: the only route is walking the responder chain to the
/// `UIApplication` object and calling `openURL:options:completionHandler:` through its
/// IMP (see `KeyboardViewController.openHostApp`). This type is the app's half: what a
/// `whisper://` URL means. Pure, so the parsing is testable without a device.
enum KeyboardURL {
    static let scheme = "whisper"

    enum Action: Equatable {
        /// `whisper://record` — open the mic and show the calm "ready" screen.
        case record
        /// `whisper://stop` — close the mic.
        case stop
        case unknown
    }

    /// `whisper://record`, `whisper://record?from=keyboard` and `whisper://record/`
    /// all mean `.record`; anything else is `.unknown` (the app does nothing).
    static func action(of url: URL) -> Action {
        guard url.scheme?.lowercased() == scheme else { return .unknown }
        // `url.host` is the first path component for `whisper://record`; a URL like
        // `whisper:record` has an empty host and the word in `path`, so both are read.
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let action = host.isEmpty ? path : host
        switch action {
        case "record": return .record
        case "stop": return .stop
        default: return .unknown
        }
    }

    /// The URL the keyboard opens for the bounce (`whisper://record`).
    static var recordURL: URL? {
        URL(string: "\(scheme)://record")
    }
}
