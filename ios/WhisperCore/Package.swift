// swift-tools-version: 5.9
import PackageDescription

// Pure Swift logic (recorder abstraction, STT clients, state machine, failure mapping).
// No UIKit/SwiftUI here, so `swift test` runs on the Mac in seconds, with no simulator.
let package = Package(
    name: "WhisperCore",
    defaultLocalization: "en",
    platforms: [.iOS("18.0"), .macOS("14.0")],
    products: [.library(name: "WhisperCore", targets: ["WhisperCore"])],
    targets: [
        .target(name: "WhisperCore"),
        .testTarget(name: "WhisperCoreTests", dependencies: ["WhisperCore"]),
    ]
)
