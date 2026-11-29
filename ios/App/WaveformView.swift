import SwiftUI
import WhisperCore

/// The status-row waveform: rounded vertical bars, newest on the right.
///
/// Same rules as Android (brief 06): bar 3 pt, gap 2 pt, minimum height 2 pt, the
/// block centred and filled edge to edge. With no history at all every slot draws at the
/// minimum height, so a flat dotted line spans the row the moment recording starts.
struct WaveformView: View {
    /// Levels oldest → newest. New samples scroll in from the right.
    let values: [Float]

    private let barWidth: CGFloat = 3
    private let gap: CGFloat = 2
    private let minimumHeight: CGFloat = 2
    private let horizontalPadding: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let innerWidth = max(0, size.width - horizontalPadding * 2)
            guard innerWidth > 0 else { return }

            let slots = slotCount(for: innerWidth)
            guard slots > 0 else { return }

            let blockWidth = CGFloat(slots) * barWidth + CGFloat(slots - 1) * gap
            let startX = horizontalPadding + (innerWidth - blockWidth) / 2
            let centreY = size.height / 2
            let maxHeight = size.height
            // Right-align a short history so the newest bar sits at the right edge.
            let offset = slots - min(values.count, slots)

            context.fill(
                Path(CGRect(x: 0, y: 0, width: size.width, height: size.height)),
                with: .color(.clear)
            )

            for slot in 0..<slots {
                let index = slot - offset
                let level = values.indices.contains(index)
                    ? min(max(values[index], 0), 1)
                    : Float(0)
                let height = min(maxHeight, minimumHeight + CGFloat(level) * (maxHeight - minimumHeight))
                let rect = CGRect(
                    x: startX + CGFloat(slot) * (barWidth + gap),
                    y: centreY - height / 2,
                    width: barWidth,
                    height: height
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(Theme.primary)
                )
            }
        }
        .accessibilityHidden(true)
        .accessibilityLabel(Text("Recording level", comment: "Accessibility label for the live microphone waveform"))
    }

    /// How many bars fit, given equal side padding.
    private func slotCount(for width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return max(0, Int((width + gap) / (barWidth + gap)))
    }
}
