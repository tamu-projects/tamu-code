// swift-tools-version: 6.0
import PackageDescription

// No external dependencies: everything is built on the system frameworks.
let package = Package(
    name: "TamuCode",
    platforms: [.macOS("27.0")],
    targets: [
        // Pure logic that depends on Foundation only.
        .target(name: "TamuCore"),
        // The app itself (SwiftUI + AppKit). Optimized for size in a release: about 290 KB less, and no slower, since
        // it mostly waits for the system's frameworks. The work that takes long is in TamuCore, which stays
        // optimized for speed (docs/measurements.md).
        .executableTarget(name: "TamuCode", dependencies: ["TamuCore"],
                          swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]),
        // Keeps the tests from beeping. Linked into the tests only.
        .target(name: "TestSilence", path: "Tests/TestSilence", publicHeadersPath: "."),
        .testTarget(name: "TamuCodeTests", dependencies: ["TamuCore", "TamuCode", "TestSilence"]),
    ]
)
