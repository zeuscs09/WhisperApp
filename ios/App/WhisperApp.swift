import SwiftUI
import WhisperCore

@main
struct WhisperApp: App {
    /// One model for the whole app: it owns the controller, so a take that is still
    /// transcribing survives a trip to Settings and back.
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if KeyboardSpikeView.requested {
                    KeyboardSpikeView()
                } else {
                    MainView(model: model)
                }
                #else
                MainView(model: model)
                #endif
            }
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-keychain-selftest") {
                    print(KeychainSecretStore.selfTest())
                }
            }
            #endif
            // SPIKE 2: the keyboard bounces here to open the mic.
            .onOpenURL { url in
                if url.scheme == SpikeShared.scheme { SpikeSession.shared.start() }
            }
        }
    }
}
