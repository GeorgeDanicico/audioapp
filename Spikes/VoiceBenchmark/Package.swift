// swift-tools-version: 6.2
import PackageDescription

// Measures the app's own speech pipeline (AudiobookCore). The app does not depend on this package.
let package = Package(
    name: "VoiceBenchmark",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "AudioApp", path: "../..")],
    targets: [
        .executableTarget(name: "VoiceBenchmark",
                          dependencies: [.product(name: "AudiobookCore", package: "AudioApp")]),
    ],
    swiftLanguageModes: [.v6]
)
