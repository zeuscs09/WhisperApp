import SwiftUI
import WhisperCore

@main
struct WhisperApp: App {
    /// One model for the whole app: it owns the controller, so a take that is still
    /// transcribing survives a trip to Settings and back.
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MainView(model: model)
        }
    }
}
