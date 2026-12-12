import UIKit
import WhisperCore

/// The keyboard's status row: one line of text (state hint, error, or the setup
/// instruction), and the transcribing spinner.
final class StatusView: UIView {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let elapsedLabel = UILabel()
    private let waveform = WaveformView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13)
        label.textColor = KeyboardTheme.hint
        label.numberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        elapsedLabel.translatesAutoresizingMaskIntoConstraints = false
        elapsedLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        elapsedLabel.textColor = KeyboardTheme.primary

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = KeyboardTheme.primary
        spinner.hidesWhenStopped = true
        spinner.isHidden = true

        addSubview(spinner)
        addSubview(label)
        addSubview(elapsedLabel)
        waveform.isHidden = true
        addSubview(waveform)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: KeyboardTheme.statusHeight),

            spinner.leadingAnchor.constraint(equalTo: leadingAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16),

            label.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: elapsedLabel.leadingAnchor, constant: -8),

            elapsedLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            elapsedLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            waveform.leadingAnchor.constraint(equalTo: leadingAnchor),
            waveform.trailingAnchor.constraint(equalTo: elapsedLabel.leadingAnchor, constant: -10),
            waveform.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            waveform.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Sets the row from the keyboard state and the strings the controller provides.
    func render(state: KeyboardUiState, text: String?, isError: Bool, level: Float = 0) {
        label.text = text
        label.textColor = isError ? KeyboardTheme.errorText : KeyboardTheme.hint
        label.accessibilityLabel = text

        let busy: Bool
        if case .transcribing = state { busy = true } else if case .opening = state { busy = true } else { busy = false }
        if busy {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }

        if case let .recording(seconds, _) = state {
            elapsedLabel.text = Self.format(seconds: seconds)
            // While recording the waveform replaces the status text (as on Android).
            waveform.isHidden = false
            label.isHidden = true
            waveform.push(level)
        } else {
            elapsedLabel.text = nil
            waveform.isHidden = true
            label.isHidden = false
            waveform.clear()
        }
    }

    /// `0:07`, `1:23` — the same shape Android shows while recording.
    static func format(seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
