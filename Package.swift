// swift-tools-version:6.0
// Leaf: a tiny, fast Markdown reader for macOS.
// Built with SwiftPM (no Xcode project needed); `./build.sh` wraps the binary into Leaf.app.
import PackageDescription

let package = Package(
    name: "Leaf",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Leaf", path: "Sources/Leaf")
    ],
    swiftLanguageModes: [.v5]
)
