import UIKit
import WhisperCore

/// The mic button: an 88 pt `primary` disc whose glyph follows the state (mic idle,
/// stop square while a take runs) inside a ring that grows with the level
/// (`1 + 0.15 * level`, the Android rule). Plain views only, so the keyboard stays cheap.
final class MicButton: UIControl {
    private let ringView = UIView()
    private let discView = UIView()
    private let iconView = UIImageView(image: UIImage(systemName: "mic.fill"))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let cancelView = UIButton(type: .system)

    /// Escape hatch while a take runs (the keyboard's small ×).
    var onCancel: (() -> Void)?

    private var isCancelling = false
    private var isTranscribing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.backgroundColor = KeyboardTheme.primary.withAlphaComponent(0.25)
        ringView.layer.cornerRadius = KeyboardTheme.micRingFrame / 2
        ringView.isUserInteractionEnabled = false
        addSubview(ringView)

        discView.translatesAutoresizingMaskIntoConstraints = false
        discView.backgroundColor = KeyboardTheme.primary
        discView.layer.cornerRadius = KeyboardTheme.micSize / 2
        discView.isUserInteractionEnabled = false
        addSubview(discView)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = KeyboardTheme.onPrimary
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = KeyboardTheme.onPrimary
        spinner.hidesWhenStopped = true
        spinner.isHidden = true
        spinner.isUserInteractionEnabled = false
        addSubview(spinner)

        cancelView.translatesAutoresizingMaskIntoConstraints = false
        cancelView.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        cancelView.tintColor = KeyboardTheme.onPrimary
        cancelView.isHidden = true
        cancelView.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        cancelView.accessibilityLabel = String(localized: "Cancel dictation", comment: "Keyboard: the small × while recording")
        addSubview(cancelView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: KeyboardTheme.micRingFrame),
            heightAnchor.constraint(equalToConstant: KeyboardTheme.micRingFrame),

            ringView.centerXAnchor.constraint(equalTo: centerXAnchor),
            ringView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: KeyboardTheme.micRingFrame),
            ringView.heightAnchor.constraint(equalToConstant: KeyboardTheme.micRingFrame),

            discView.centerXAnchor.constraint(equalTo: centerXAnchor),
            discView.centerYAnchor.constraint(equalTo: centerYAnchor),
            discView.widthAnchor.constraint(equalToConstant: KeyboardTheme.micSize),
            discView.heightAnchor.constraint(equalToConstant: KeyboardTheme.micSize),

            iconView.centerXAnchor.constraint(equalTo: discView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: discView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),

            spinner.centerXAnchor.constraint(equalTo: discView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: discView.centerYAnchor),

            cancelView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2),
            cancelView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            cancelView.widthAnchor.constraint(equalToConstant: 28),
            cancelView.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Applies the reduced keyboard state. `level` is only used while recording.
    func render(_ state: KeyboardUiState, level: Float) {
        switch state {
        case .idle:
            setMode(recording: false, transcribing: false, cancelling: false, level: 0)
            accessibilityLabel = String(localized: "Start dictation", comment: "Keyboard: the mic button when idle")
        case .opening:
            setMode(recording: false, transcribing: true, cancelling: false, level: 0)
            accessibilityLabel = String(localized: "Opening Whisper…", comment: "Keyboard: the mic button while the app opens")
        case .recording:
            setMode(recording: true, transcribing: false, cancelling: true, level: level)
            accessibilityLabel = String(localized: "Stop dictation", comment: "Keyboard: the mic button while recording")
        case .transcribing:
            setMode(recording: false, transcribing: true, cancelling: false, level: 0)
            accessibilityLabel = String(localized: "Transcribing…", comment: "Keyboard: the mic button while transcribing")
        case .result, .message:
            setMode(recording: false, transcribing: false, cancelling: false, level: 0)
            accessibilityLabel = String(localized: "Start dictation", comment: "Keyboard: the mic button when idle")
        case .noAccess:
            setMode(recording: false, transcribing: false, cancelling: false, level: 0)
            isEnabled = false
            accessibilityLabel = String(localized: "Full Access is off", comment: "Keyboard: the mic button without Full Access")
            return
        }
        isEnabled = true
    }

    private func setMode(recording: Bool, transcribing: Bool, cancelling: Bool, level: Float) {
        // Recording keeps the brand green: the stop square and the level ring carry the state.
        discView.backgroundColor = KeyboardTheme.primary
        iconView.image = UIImage(systemName: recording ? "stop.fill" : "mic.fill")
        iconView.isHidden = transcribing
        if transcribing {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        isTranscribing = transcribing
        isCancelling = cancelling
        cancelView.isHidden = !cancelling

        let scale = recording ? 1.0 + 0.15 * CGFloat(min(max(level, 0), 1)) : 1.0
        UIView.animate(withDuration: 0.08, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.ringView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    /// The keyboard's haptic: one light tap per press, no sound.
    func playTap() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The × sticks out of the ring's top-right corner; keep it tappable.
        if isCancelling, cancelView.frame.insetBy(dx: -8, dy: -8).contains(point) {
            return true
        }
        return super.point(inside: point, with: event)
    }
}
