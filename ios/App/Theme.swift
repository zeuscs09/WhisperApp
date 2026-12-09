import SwiftUI
import UIKit

/// Colour and metric tokens shared by every screen.
///
/// Values are the Android palette (brief 10): a warm paper surface, a clay accent. Each
/// token is a dynamic `UIColor` provider, so light and dark mode come for free and no
/// view has to read `colorScheme` and branch.
enum Theme {
    // Markup colours (light / dark).

    /// Screen background.
    static let surface = dynamic(light: 0xF2F5F1, dark: 0x161C1A)
    /// Cards and raised surfaces.
    static let key = dynamic(light: 0xDDE7E1, dark: 0x26302D)
    /// Text and icons drawn on `key`.
    static let onKey = dynamic(light: 0x1F2B27, dark: 0xE3EDE8)
    /// Accent: the mic button, the level ring.
    static let primary = dynamic(light: 0x0E7C6B, dark: 0x4DBFA8)
    /// Text and icons drawn on `primary`.
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x10201C)
    /// The mic button while the microphone is open.
    static let recording = dynamic(light: 0xC98A00, dark: 0xFFD166)
    /// Error and message text.
    static let errorText = dynamic(light: 0xA3341B, dark: 0xFFB4A1)
    /// Secondary text: hints, captions, the idle waveform.
    static let hint = dynamic(light: 0x5B6B65, dark: 0x9AAAA3)

    // Metrics.

    static let keyCornerRadius: CGFloat = 14
    static let cardCornerRadius: CGFloat = 16

    /// The ring stroke around the mic while recording.
    static let ringLineWidth: CGFloat = 2

    /// The mic button diameter; the ring around it is drawn inside `micRingFrame`.
    static let micButtonSize: CGFloat = 96
    /// Big enough that the ring at `1.0 + 0.15 * level` never clips.
    static let micRingFrame: CGFloat = 112
    /// Minimum touch target for icon buttons (Apple HIG).
    static let touchTarget: CGFloat = 48

    /// `Color(uiColor:)` keeps the dynamic provider intact, so the value still
    /// follows the system appearance instead of freezing at creation time.
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    /// `0xRRGGBB` in the sRGB space, fully opaque.
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
