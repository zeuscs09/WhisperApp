import Combine
import SwiftUI
import WhisperCore

/// The one screen (spec §3): gear, status row, mic button, hint, result card.
///
/// Everything is laid out in a `ScrollView` so Dynamic Type at accessibility sizes can
/// grow without clipping, and every colour comes from `Theme`, so Dark Mode needs no
/// extra branches here.
struct MainView: View {
    @Bindable var model: AppModel

    @State private var showSettings = false
    @State private var copiedRecently = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var levelHistory = LevelHistory()

    /// 30 Hz is plenty for a level bar and cheap next to the audio tap.
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                statusRow
                micButton
                Text(hintText)
                    .font(.footnote)
                    .foregroundStyle(Theme.hint)
                    .multilineTextAlignment(.center)
                if model.micPermissionDenied {
                    permissionBanner
                }
                resultCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.surface.ignoresSafeArea())
        .onReceive(tick) { _ in
            advanceWaveform()
        }
        .onChange(of: model.isRecording) { _, recording in
            if !recording {
                levelHistory.clear()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
        }
        .onAppear {
            model.refreshMicPermission()
            #if DEBUG
            AutoRun.scheduleIfRequested(model: model)
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Coming back from Settings: permission may have changed while we were away.
            model.refreshMicPermission()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            Text(verbatim: "Whisper")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.onKey)
            Spacer(minLength: 8)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .foregroundStyle(Theme.onKey)
                    .frame(width: Theme.touchTarget, height: Theme.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Settings", comment: "Accessibility label for the gear button"))
        }
    }

    // MARK: Status row

    /// Exactly one of three things: the live waveform, the transcribing spinner, or a
    /// message. Idle shows nothing (the hint under the mic already says what to do).
    @ViewBuilder
    private var statusRow: some View {
        Group {
            if model.isRecording {
                WaveformView(values: levelHistory.values)
                    .frame(height: 24)
            } else if model.isTranscribing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.primary)
                    Text("Transcribing…", comment: "Status line: a take is being transcribed")
                        .font(.footnote)
                        .foregroundStyle(Theme.hint)
                        .lineLimit(1)
                }
            } else if let message = model.state.messageValue {
                messageView(message)
            } else {
                Color.clear
            }
        }
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.15), value: model.state)
    }

    private func messageView(_ message: MessageParts) -> some View {
        let text = MessageText.text(for: message.message, provider: message.provider, httpCode: message.httpCode)
        let opensSettings = MessageText.opensSettings(message.message)
        return Button {
            if opensSettings {
                showSettings = true
            }
        } label: {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.errorText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!opensSettings)
        .accessibilityHint(opensSettings
                           ? Text("Opens Settings", comment: "Accessibility hint: the message opens Settings")
                           : Text(verbatim: ""))
    }

    // MARK: Mic

    private var micButton: some View {
        ZStack {
            Circle()
                .fill(Theme.primary.opacity(0.25))
                .frame(width: Theme.micButtonSize, height: Theme.micButtonSize)
                .scaleEffect(model.isRecording ? 1.0 + 0.15 * CGFloat(model.recordingLevel) : 1.0)
                .animation(.easeOut(duration: 0.1), value: model.recordingLevel)

            Button {
                model.toggleRecording()
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Theme.onPrimary)
                    .frame(width: Theme.micButtonSize, height: Theme.micButtonSize)
                    .background(
                        Circle().fill(model.isRecording ? Theme.recording : Theme.primary)
                    )
                    .scaleEffect(model.isRecording ? 1.04 : 1.0)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: model.isRecording)
            }
            .buttonStyle(.plain)
            .disabled(model.isTranscribing)
            .accessibilityLabel(
                model.isRecording
                    ? Text("Stop recording", comment: "Accessibility label for the mic button while recording")
                    : Text("Start recording", comment: "Accessibility label for the mic button when idle")
            )
        }
        .frame(width: Theme.micRingFrame, height: Theme.micRingFrame)
        .opacity(model.isTranscribing ? 0.5 : 1)
    }

    private var hintText: String {
        if model.isRecording {
            return String(localized: "Tap to stop", comment: "Hint under the mic while recording")
        }
        return String(localized: "Tap to talk", comment: "Hint under the mic")
    }

    // MARK: Permission banner

    private var permissionBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mic.slash")
                .foregroundStyle(Theme.errorText)
            VStack(alignment: .leading, spacing: 8) {
                Text("Whisper needs the microphone to hear you.", comment: "Banner: microphone permission was refused")
                    .font(.footnote)
                    .foregroundStyle(Theme.onKey)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    openSystemSettings()
                } label: {
                    Text("Open Settings", comment: "Banner button: opens the system settings for this app")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.primary))
                        .foregroundStyle(Theme.onPrimary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.cardCornerRadius).fill(Theme.key))
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: Result

    @ViewBuilder
    private var resultCard: some View {
        if let text = model.lastResult, !text.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                    .font(.body)
                    .foregroundStyle(Theme.onKey)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 12) {
                    Button {
                        model.copyLastResult()
                        flashCopied()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copiedRecently ? "checkmark" : "doc.on.doc")
                            Text(
                                copiedRecently
                                    ? String(localized: "Copied ✓", comment: "Result card button after copying")
                                    : String(localized: "Copy", comment: "Result card button: copy the text again")
                            )
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Theme.primary))
                        .foregroundStyle(Theme.onPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        copyResetTask?.cancel()
                        copiedRecently = false
                        model.clearResult()
                    } label: {
                        Text("Clear", comment: "Result card button: discard the result")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().strokeBorder(Theme.onKey.opacity(0.25)))
                            .foregroundStyle(Theme.onKey)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: Theme.cardCornerRadius).fill(Theme.key))
        }
    }

    /// "Copied ✓" for 1.5 s, then back to "Copy".
    private func flashCopied() {
        copiedRecently = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            copiedRecently = false
        }
    }

    // MARK: Waveform feed

    /// One level sample per tick while recording, from the state the ring also reads, so
    /// the two can never disagree. Cleared as soon as recording stops.
    private func advanceWaveform() {
        guard model.isRecording else {
            if !levelHistory.values.isEmpty {
                levelHistory.clear()
            }
            return
        }

        // The canvas centres and right-aligns whatever it is given, so the history
        // only needs to be "long enough for any iPhone width".
        levelHistory.push(model.recordingLevel)
    }
}

/// The three values a `.message` state carries, unpacked for the view.
struct MessageParts {
    let message: UiMessage
    let provider: String?
    let httpCode: Int?
}

extension DictationState {
    /// The message this state carries, if any.
    var messageValue: MessageParts? {
        if case let .message(message, provider, httpCode) = self {
            return MessageParts(message: message, provider: provider, httpCode: httpCode)
        }
        return nil
    }
}
