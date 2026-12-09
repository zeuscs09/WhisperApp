import UIKit
import WhisperCore

/// The keyboard's colour tokens: the **Android** palette (`android/.../values/colors.xml`
/// and its `values-night` twins), as dynamic `UIColor`s so light and dark come for
/// free. The keyboard extension does not get the app's asset catalog, so the values are
/// copied here — keep them in step with `Theme.swift` (which wraps the same numbers).
enum KeyboardTheme {
    static let surface = dynamic(light: 0xF4F2EA, dark: 0x1C1A17)
    static let key = dynamic(light: 0xE7E1D4, dark: 0x2F2C27)
    /// The pressed state of a bottom key (Android's `key_pressed`).
    static let keyPressed = dynamic(light: 0xD9D1C0, dark: 0x3D3933)
    static let onKey = dynamic(light: 0x2B2520, dark: 0xEDE8DD)
    static let primary = dynamic(light: 0xCD6F4D, dark: 0xE08A68)
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x1C1A17)
    static let recording = dynamic(light: 0xB4512F, dark: 0xF0A07F)
    static let errorText = dynamic(light: 0xA3341B, dark: 0xFFB4A1)
    static let hint = dynamic(light: 0x6B625A, dark: 0xA89F94)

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
