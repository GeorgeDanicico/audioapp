// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpeechSpike",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SpeechSpike",
            path: "Sources/SpeechSpike"
        )
    ]
)
