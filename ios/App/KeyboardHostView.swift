import SwiftUI
import WhisperCore

/// The screen the keyboard bounced to (`whisper://record`), brief 11.
///
/// Saying only "Whisper keyboard is ready. Swipe back to your app." is deliberate: the
/// owner is mid-switch between apps, so the screen must not start anything or ask
/// anything. The mic is warm in the background; the keyboard's next tap records. A mic
/// that could not be opened (permission refused, session busy) is stated calmly instead
/// of failing silently later.
struct KeyboardHostView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 48)

                Image(systemName: model.keyboard.isMicOpen ? "keyboard.badge.ellipsis" : "mic.slash")
                    .font(.system(size: 56, weight: .regular))
                    .foregroundStyle(model.keyboard.isMicOpen ? Theme.primary : Theme.errorText)

                Text(model.keyboard.isMicOpen
                     ? String(localized: "Whisper keyboard is ready.", comment: "Calm screen after the keyboard opened the app: the mic is warm")
                     : String(localized: "Whisper could not open the microphone.", comment: "Calm screen after the keyboard opened the app: the mic refused"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onKey)
                    .multilineTextAlignment(.center)

                Text(model.keyboard.isMicOpen
                     ? String(localized: "Swipe back to your app.", comment: "Calm screen: how to return to the app being typed in")
                     : String(localized: "Check the microphone permission in Settings, then open Whisper from the keyboard again.", comment: "Calm screen when the mic is unavailable"))
                    .font(.body)
                    .foregroundStyle(Theme.hint)
                    .multilineTextAlignment(.center)

                if !model.keyboard.isMicOpen, let reason = model.keyboard.micOpenError {
                    Text(reason)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.hint)
                        .multilineTextAlignment(.center)
                }

                Button {
                    model.dismissKeyboardReadyScreen()
                } label: {
                    Text("Back to Whisper", comment: "Calm screen button: leave the calm screen, the mic stays warm")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.primary))
                        .foregroundStyle(Theme.onPrimary)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.surface.ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }
}
