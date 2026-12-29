// swift-tools-version: 5.10
import PackageDescription

// Turns recordings into notes and scores them. No screens and no storage, so the
// tests run on the Mac with `swift test`.
let package = Package(
    name: "MusicEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MusicEngine", targets: ["MusicEngine"])],
    targets: [
        // Optimised in debug builds too: this is all number crunching, and many times slower without it.
        .target(name: "MusicEngine", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "MusicEngineTests", dependencies: ["MusicEngine"], resources: [.copy("Fixtures")]),
    ]
)
