import SwiftUI
import WhisperCore

@main
struct WhisperApp: App {
    /// One model for the whole app: it owns the controller, so a take that is still
    /// transcribing survives a trip to Settings and back. It also owns the keyboard
    /// bridge and the warm mic (brief 11).
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if KeyboardHostDebugView.requested {
                    KeyboardHostDebugView()
                } else if model.keyboardReadyScreen {
                    KeyboardHostView(model: model)
                } else {
                    MainView(model: model)
                }
                #else
                if model.keyboardReadyScreen {
                    KeyboardHostView(model: model)
                } else {
                    MainView(model: model)
                }
                #endif
            }
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-keychain-selftest") {
                    print(KeychainSecretStore.selfTest())
                }
            }
            #endif
            // iOS can cancel the keyboard bridge while the app is suspended: rebind it
            // whenever the app is in front again.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.restartBridgeIfNeeded() }
            }
            // The keyboard bounced here (`whisper://record`) or asked us to stop.
            .onOpenURL { url in
                model.handleKeyboardURL(url)
            }
        }
    }
}
