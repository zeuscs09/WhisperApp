import UIKit
import WhisperCore

/// The Whisper keyboard (brief 11): status row, big mic button, bottom key row.
///
/// The keyboard **cannot record** (proven on the iPad: `AVAudioRecorder.record()` fails,
/// `AVAudioEngine` fails with 2003329396), so it reads the app's warm mic over loopback
/// (`BridgeClient`) and the app transcribes. This controller owns only UI and polling:
/// every state decision is `KeyboardReducer.uiState` in `WhisperCore`, fed the app's last
/// answer, `hasFullAccess` and the clock.
///
/// Flow:
/// - tap the mic; if the app answers within `BridgeTiming.startAnswerTimeout`, `/start`
///   is sent and recording begins on the next poll — no bounce;
/// - otherwise "Opening Whisper…", the app is opened with `whisper://record` (through the
///   responder-chain trick, the only one a keyboard has), and when the keyboard is
///   visible again the owner taps once more. **The keyboard never starts recording by
///   itself**: the owner is mid-switch and a take that begins by itself would be lost;
/// - while recording the mic turns `recording`, the ring follows the level, the status
///   row counts seconds; a second tap sends `/stop`; the × sends `/cancel`;
/// - a result is typed with `insertText` (once per id), then `/ack?id=`.
final class KeyboardViewController: UIInputViewController {
    // MARK: Views

    private let statusView = StatusView()
    private let micButton = MicButton()
    private let hintLabel = UILabel()

    private var globeKey: KeyButton?
    private var spaceKey: KeyButton?
    private var backspaceKey: KeyButton?
    private var returnKey: KeyButton?

    // MARK: State

    private let client = BridgeClient()
    private var lastState: BridgeState?
    private var display = KeyboardDisplay()
    private var uiState: KeyboardUiState = .idle

    private var pollTask: Task<Void, Never>?
    private var visible = false
    /// Set when the keyboard came back after a bounce; the next tap records without a
    /// second round trip (the app was just opened for exactly that).
    private var awaitingReadyTap = false
    /// True from this keyboard's own `/start` until its result is typed. A result nobody here
    /// asked for (left over from an earlier field, hidden keyboard, lost ack) is acked and dropped,
    /// never typed into whatever field happens to be focused now.
    private var takeInFlight = false
    /// True between a tap that found the app cold and the first `/state` that answers:
    /// while it holds, "Opening Whisper…" is shown even though no poll can succeed yet.
    private var bouncePending = false

    private var backspaceRepeatTimer: Timer?
    private var messageClearTask: Task<Void, Never>?

    private var now: TimeInterval { Date().timeIntervalSince1970 }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = KeyboardTheme.surface
        buildLayout()

        view.heightAnchor.constraint(equalToConstant: KeyboardTheme.keyboardHeight).isActive = true
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)

        addActions()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visible = true
        // Coming back from the bounce: the app should be warm now. Polling starts
        // right away; the reducer decides what to show from the first answer.
        startPolling()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        stopPolling()
        awaitingReadyTap = false
        takeInFlight = false
        micButton.render(.idle, level: 0)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // `needsInputModeSwitchKey` is only final once the input view is installed, so
        // the globe is toggled here rather than in `viewDidLoad`.
        globeKey?.isHidden = !needsInputModeSwitchKey
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // iPad: a wider keyboard keeps the same 264 pt rows; only the keys stretch.
        view.layoutIfNeeded()
    }

    // MARK: Layout

    private func buildLayout() {
        let globe = KeyButton(symbol: "globe")
        globe.addTarget(self, action: #selector(globeTapped), for: .touchUpInside)
        globe.isHidden = true

        let space = KeyButton(symbol: "space")
        space.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)

        let backspace = KeyButton(symbol: "delete.left")
        backspace.addTarget(self, action: #selector(backspaceTapped), for: .touchDown)
        backspace.addTarget(self, action: #selector(backspaceUp), for: [.touchUpInside, .touchCancel, .touchUpOutside])

        let enter = KeyButton(symbol: "return")
        enter.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)

        // Haptic on touch-down (not on tap: the finger lands first) and *no* event
        // consumed, so the button still receives its touch-up and fires its action.
        for key in [globe, space, backspace, enter] {
            key.addTarget(self, action: #selector(keyTouchedDown(_:)), for: .touchDown)
        }

        globeKey = globe
        spaceKey = space
        backspaceKey = backspace
        returnKey = enter

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = KeyboardTheme.hint
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 1
        hintLabel.adjustsFontSizeToFitWidth = true
        hintLabel.minimumScaleFactor = 0.8

        let keyRow = UIStackView(arrangedSubviews: [globe, space, backspace, enter])
        keyRow.translatesAutoresizingMaskIntoConstraints = false
        keyRow.axis = .horizontal
        keyRow.spacing = KeyboardTheme.keyGap
        keyRow.distribution = .fill
        keyRow.alignment = .fill
        // Globe, backspace and return are fixed 56 pt wide; the space key takes the rest
        // (on iPad the row is wide enough that this looks deliberate, not stretched).
        for key in [globe, backspace, enter] {
            key.widthAnchor.constraint(equalToConstant: 56).isActive = true
        }
        // `isHidden` keys are removed from a stack's layout, so the space key is the only
        // flexible width in every case.
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)

        view.addSubview(statusView)
        view.addSubview(micButton)
        view.addSubview(hintLabel)
        view.addSubview(keyRow)

        NSLayoutConstraint.activate([
            statusView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            statusView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KeyboardTheme.sideMargin),
            statusView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KeyboardTheme.sideMargin),

            micButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            micButton.topAnchor.constraint(equalTo: statusView.bottomAnchor, constant: 2),

            hintLabel.topAnchor.constraint(equalTo: micButton.bottomAnchor, constant: -2),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KeyboardTheme.sideMargin),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KeyboardTheme.sideMargin),

            keyRow.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 4),
            keyRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KeyboardTheme.sideMargin),
            keyRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KeyboardTheme.sideMargin),
            keyRow.heightAnchor.constraint(equalToConstant: KeyboardTheme.keyHeight),
            keyRow.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
        ])

        render()
    }

    private func addActions() {
        micButton.addTarget(self, action: #selector(micTapped(_:)), for: .touchUpInside)
        micButton.onCancel = { [weak self] in
            self?.cancelTake()
        }
    }

    // MARK: Polling

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.visible {
                await self.apply(answer: await self.client.state())
                // Faster while recording so the waveform moves; the app only reports the
                // level, so a poll is the only way to see it.
                var interval = BridgeTiming.pollInterval
                if case .recording = self.uiState { interval = 0.15 }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Folds one answer into the display + state and renders. Also inserts a pending
    /// result, exactly once per id.
    @MainActor
    private func apply(answer: BridgeClient.Result) async {
        switch answer {
        case .noAnswer:
            display = KeyboardReducer.pruning(display, now: now)
            lastState = nil
        case let .answer(state):
            lastState = state
            if let note = state.message, !note.isEmpty {
                // The app sent a message: put it on screen for `messageLifetime` and
                // remember it, so the next polls (which may already be idle) keep it.
                if display.note?.text != note || (display.note?.expiresAt ?? 0) <= now {
                    display = KeyboardReducer.markingMessage(note, at: now, in: display)
                    scheduleMessageClear(at: (display.note?.expiresAt ?? now))
                }
            }
            if let result = state.result {
                insertIfNeeded(result)
            }
        }
        render()
    }

    /// Types a result once, then acks it. A lost `/ack` re-serves the same id, which the
    /// display's `insertedIds` remembers, so nothing is typed twice.
    private func insertIfNeeded(_ result: BridgeResult) {
        guard !display.insertedIds.contains(result.id) else { return }
        display = KeyboardReducer.markingInserted(result, in: display)
        guard takeInFlight else {
            Task { [client] in await client.ack(id: result.id) }
            return
        }
        takeInFlight = false

        if let text = KeyboardReducer.textToInsert(result, before: textDocumentProxy.documentContextBeforeInput) {
            textDocumentProxy.insertText(text)
        }
        Task { [client] in
            await client.ack(id: result.id)
        }
        // After typing, the keyboard is idle again; the next poll follows the app's phase.
    }

    private func scheduleMessageClear(at expiresAt: TimeInterval) {
        messageClearTask?.cancel()
        let delay = max(0, expiresAt - now) + 0.05
        messageClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.display = KeyboardReducer.pruning(self.display, now: self.now)
            self.render()
        }
    }

    // MARK: Rendering

    private func render() {
        let inputs = KeyboardInputs(
            state: lastState,
            hasFullAccess: hasFullAccess,
            now: now,
            display: display
        )
        var state = KeyboardReducer.uiState(inputs: inputs)
        if bouncePending, state == .idle {
            // An idle answer from a live app: the bounce worked. Stay idle — the
            // keyboard never starts recording by itself while the owner is mid-switch —
            // and say "Ready, tap the mic". Any non-idle answer (busy, message, no
            // access) simply ends the "opening" phase.
            bouncePending = false
            awaitingReadyTap = true
        } else if bouncePending {
            bouncePending = false
        }
        // "Ready, tap the mic" belongs to the idle row only; once the owner starts a
        // take (or the app reports anything) the hint is history.
        if state != .idle {
            awaitingReadyTap = false
        }
        uiState = state

        let level: Float
        if case let .recording(_, currentLevel) = state { level = currentLevel } else { level = 0 }
        micButton.render(state, level: level)

        let statusText = statusText(for: state)
        let isError: Bool
        switch state {
        case .message, .noAccess: isError = true
        default: isError = false
        }
        statusView.render(state: state, text: statusText, isError: isError, level: level)

        hintLabel.text = hint(for: state)
        setKeysEnabled(for: state)
    }

    private func statusText(for state: KeyboardUiState) -> String? {
        switch state {
        case .idle:
            if awaitingReadyTap, lastState != nil {
                return String(localized: "Ready, tap the mic", comment: "Keyboard status: the app is warm after the bounce")
            }
            return String(localized: "Tap the mic to dictate", comment: "Keyboard status: idle, app warm or unknown")
        case .opening:
            return String(localized: "Opening Whisper…", comment: "Keyboard status: bouncing to the app")
        case .recording:
            return nil // the elapsed time label carries the whole row
        case .transcribing:
            return String(localized: "Transcribing…", comment: "Keyboard status: a take is with the provider")
        case let .result(result):
            return result.text
        case let .message(text, _):
            return text
        case .noAccess:
            return fullAccessHint
        }
    }

    private var fullAccessHint: String {
        String(localized: "Allow Full Access for Whisper in Settings → General → Keyboard → Keyboards → Whisper.", comment: "Keyboard status: Full Access is off")
    }

    private func hint(for state: KeyboardUiState) -> String {
        switch state {
        case .recording:
            return String(localized: "Tap the mic to stop", comment: "Keyboard hint while recording")
        case .transcribing:
            return String(localized: "One moment…", comment: "Keyboard hint while transcribing")
        case .noAccess:
            return String(localized: "Without Full Access Whisper cannot reach the app.", comment: "Keyboard hint without Full Access")
        default:
            return String(localized: "Hold nothing: tap, speak, tap.", comment: "Keyboard hint when idle")
        }
    }

    /// Keys stay usable while transcribing **except** globe, so the owner can always
    /// leave the keyboard. The mic is disabled by `MicButton` itself for `noAccess`.
    private func setKeysEnabled(for state: KeyboardUiState) {
        var enabled = true
        switch state {
        case .transcribing: enabled = false
        case .noAccess: enabled = true
        default: enabled = true
        }
        for key in [spaceKey, backspaceKey, returnKey] {
            key?.isEnabled = enabled
            key?.alpha = enabled ? 1 : 0.4
        }
        globeKey?.isEnabled = true
        globeKey?.alpha = 1
    }

    // MARK: Mic

    @objc private func micTapped(_ sender: MicButton) {
        sender.playTap()
        switch uiState {
        case .recording:
            Task { [weak self] in
                guard let self else { return }
                await self.apply(answer: await self.client.stop())
            }
        case .transcribing:
            // Busy: a tap here asks the app for the next take as soon as this one lands.
            Task { [weak self] in
                guard let self else { return }
                self.takeInFlight = true
                await self.apply(answer: await self.client.start())
            }
        case .opening:
            // Mid-bounce: the owner has already been sent to the app; nothing to do.
            break
        case .noAccess:
            break
        case .idle, .result, .message:
            // Always with the live "is the app warm?" check first, so a cold app
            // bounces instead of failing silently.
            startFromTap()
        }
    }

    /// First tap: ask the app *now* (never a stale poll). Warm → start. Cold → bounce.
    private func startFromTap() {
        Task { [weak self] in
            guard let self else { return }
            let answer = await self.client.state(timeout: BridgeTiming.startAnswerTimeout)
            switch answer {
            case let .answer(state):
                self.lastState = state
                if let result = state.result {
                    self.insertIfNeeded(result)
                }
                if KeyboardReducer.isStale(state, now: self.now) {
                    self.openHostApp()
                    self.applyOpening()
                    return
                }
                self.awaitingReadyTap = false
                self.takeInFlight = true
                await self.apply(answer: await self.client.start())
            case .noAnswer:
                self.openHostApp()
                self.applyOpening()
            }
        }
    }

    private func applyOpening() {
        bouncePending = true
        lastState = nil
        uiState = .opening
        micButton.render(.opening, level: 0)
        statusView.render(state: .opening, text: statusText(for: .opening), isError: false)
        hintLabel.text = hint(for: .opening)
    }

    private func cancelTake() {
        micButton.playTap()
        Task { [weak self] in
            guard let self else { return }
            await self.apply(answer: await self.client.cancel())
        }
    }

    /// Keys have no public way to open their app. Walk the responder chain to the
    /// `UIApplication` object and call `openURL:options:completionHandler:` through its
    /// IMP — the old `openURL:` is a no-op on modern iOS (lead, 9 Dec). Returns false
    /// when no `UIApplication` is reachable, in which case the row says so.
    @discardableResult
    private func openHostApp() -> Bool {
        guard let url = KeyboardURL.recordingApp() else { return false }
        var responder: UIResponder? = self
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        while let current = responder {
            if current.responds(to: selector),
               String(describing: type(of: current)).contains("UIApplication") {
                typealias OpenFunction = @convention(c) (AnyObject, Selector, URL, [String: Any], ((Bool) -> Void)?) -> Void
                let function = unsafeBitCast(current.method(for: selector), to: OpenFunction.self)
                function(current, selector, url, [:]) { _ in }
                return true
            }
            responder = current.next
        }
        return false
    }

    // MARK: Bottom keys

    @objc private func keyTouchedDown(_ sender: KeyButton) {
        sender.playTap()
    }

    @objc private func globeTapped() {
        // Next input mode. (`handleInputModeList(from:with:)` needs the triggering event
        // or a view on this SDK; a `.touchUpInside` action carries neither.)
        advanceToNextInputMode()
    }

    @objc private func spaceTapped() {
        textDocumentProxy.insertText(" ")
    }

    @objc private func backspaceTapped() {
        textDocumentProxy.deleteBackward()
        scheduleBackspaceRepeat()
    }

    @objc private func backspaceUp() {
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
    }

    /// Held backspace: delete every 60 ms after the first 400 ms (Android's rule).
    private func scheduleBackspaceRepeat() {
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                    self?.textDocumentProxy.deleteBackward()
                }
            }
        }
    }

    @objc private func returnTapped() {
        textDocumentProxy.insertText("\n")
    }
}

/// The URL the keyboard opens for the bounce. Kept next to the client that owns the
/// channel so the scheme and the port have one home each.
enum KeyboardURL {
    static let scheme = "whisper"

    static func recordingApp() -> URL? {
        URL(string: "\(scheme)://record")
    }
}
