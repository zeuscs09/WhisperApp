import UIKit

/// Recent microphone levels as rounded vertical bars across the status row (the
/// Android `WaveformView` rule: 3 pt bars, 2 pt gap, 2 pt minimum, `primary`, newest on
/// the right). The keyboard polls the app, so a level arrives every poll while recording.
final class WaveformView: UIView {
    private static let barWidth: CGFloat = 3
    private static let barGap: CGFloat = 2
    private static let minBar: CGFloat = 2

    private var levels: [Float] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    private var barCount: Int {
        max(0, Int((bounds.width + Self.barGap) / (Self.barWidth + Self.barGap)))
    }

    func push(_ level: Float) {
        levels.append(min(max(level, 0), 1))
        let overflow = levels.count - max(barCount, 1)
        if overflow > 0 { levels.removeFirst(overflow) }
        setNeedsDisplay()
    }

    func clear() {
        guard !levels.isEmpty else { return }
        levels.removeAll()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let count = barCount
        guard count > 0 else { return }
        let pitch = Self.barWidth + Self.barGap
        let total = CGFloat(count) * pitch - Self.barGap
        let startX = (bounds.width - total) / 2
        KeyboardTheme.primary.setFill()
        let shown = levels.suffix(count)
        let blanks = count - shown.count
        for slot in 0..<count {
            let level: CGFloat = slot < blanks ? 0 : CGFloat(shown[shown.startIndex + (slot - blanks)])
            let height = max(Self.minBar, level * bounds.height)
            let bar = CGRect(
                x: startX + CGFloat(slot) * pitch,
                y: (bounds.height - height) / 2,
                width: Self.barWidth,
                height: height
            )
            UIBezierPath(roundedRect: bar, cornerRadius: Self.barWidth / 2).fill()
        }
    }
}
