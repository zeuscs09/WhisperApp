import UIKit
import WhisperCore

/// One bottom key of the keyboard: a rounded `key`-coloured button with an SF Symbol or
/// text, a pressed colour and a haptic on touch-down.
///
/// Kept a plain `UIButton` subclass (not a SwiftUI view) because the keyboard extension
/// must stay light: it runs inside the host app's memory budget.
final class KeyButton: UIButton {
    private let normalFill = KeyboardTheme.key
    private let pressedFill = KeyboardTheme.keyPressed

    init(symbol: String, pointSize: CGFloat = 20, label: String? = nil) {
        super.init(frame: .zero)
        let configuration = UIButton.Configuration.filled()
        var filled = configuration
        filled.baseBackgroundColor = normalFill
        filled.baseForegroundColor = KeyboardTheme.onKey
        filled.cornerStyle = .fixed
        filled.background.cornerRadius = KeyboardTheme.keyCornerRadius
        filled.contentInsets = .zero
        filled.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        )
        self.configuration = filled
        self.configurationUpdateHandler = { [weak self] button in
            guard let self else { return }
            var updated = button.configuration
            updated?.baseBackgroundColor = button.isHighlighted ? self.pressedFill : self.normalFill
            button.configuration = updated
        }
        if let label {
            setTitle(label, for: .normal)
            setTitleColor(KeyboardTheme.onKey, for: .normal)
        }
        accessibilityLabel = label
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// The keyboard's haptic: no sound, one light tap per press.
    func playTap() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }
}
