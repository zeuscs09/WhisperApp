import UIKit
import WhisperCore

/// The keyboard's colour tokens: the **Android** palette (`android/.../values/colors.xml`
/// and its `values-night` twins), as dynamic `UIColor`s so light and dark come for
/// free. The keyboard extension does not get the app's asset catalog, so the values are
/// copied here — keep them in step with `Theme.swift` (which wraps the same numbers).
enum KeyboardTheme {
    static let surface = dynamic(light: 0xF2F5F1, dark: 0x161C1A)
    static let key = dynamic(light: 0xDDE7E1, dark: 0x26302D)
    /// The pressed state of a bottom key (Android's `key_pressed`).
    static let keyPressed = dynamic(light: 0xCCDAD2, dark: 0x323E3A)
    static let onKey = dynamic(light: 0x1F2B27, dark: 0xE3EDE8)
    static let primary = dynamic(light: 0x0E7C6B, dark: 0x4DBFA8)
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x10201C)
    static let recording = dynamic(light: 0xC98A00, dark: 0xFFD166)
    static let errorText = dynamic(light: 0xA3341B, dark: 0xFFB4A1)
    static let hint = dynamic(light: 0x5B6B65, dark: 0x9AAAA3)

    // Metrics (brief 11). The keyboard sets its own height with a constraint; the 264 pt
    // is what the rows need (status 32 + ring frame 112 + hint 16 + keys 48 + gaps).
    static let keyboardHeight: CGFloat = 264
    static let sideMargin: CGFloat = 8
    static let keyGap: CGFloat = 8
    static let keyHeight: CGFloat = 48
    static let keyCornerRadius: CGFloat = 10
    static let micSize: CGFloat = 88
    /// The ring around the mic grows to `1 + 0.15 * level`, so it needs the headroom.
    static let micRingFrame: CGFloat = 112
    static let statusHeight: CGFloat = 32

    private static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        }
    }
}

private extension UIColor {
    /// `0xRRGGBB`, fully opaque, sRGB.
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
