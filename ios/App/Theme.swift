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
    static let surface = dynamic(light: 0xF4F2EA, dark: 0x1C1A17)
    /// Cards and raised surfaces.
    static let key = dynamic(light: 0xE7E1D4, dark: 0x2F2C27)
    /// Text and icons drawn on `key`.
    static let onKey = dynamic(light: 0x2B2520, dark: 0xEDE8DD)
    /// Accent: the mic button, the level ring.
    static let primary = dynamic(light: 0xCD6F4D, dark: 0xE08A68)
    /// Text and icons drawn on `primary`.
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x1C1A17)
    /// The mic button while the microphone is open.
    static let recording = dynamic(light: 0xB4512F, dark: 0xF0A07F)
    /// Error and message text.
    static let errorText = dynamic(light: 0xA3341B, dark: 0xFFB4A1)
    /// Secondary text: hints, captions, the idle waveform.
    static let hint = dynamic(light: 0x6B625A, dark: 0xA89F94)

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
