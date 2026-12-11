// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudioApp",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AudiobookCore", targets: ["AudiobookCore"]),
        .executable(name: "AudioApp", targets: ["AudioApp"]),
    ],
    dependencies: [
        // Kokoro-82M on Core ML (natural voices). Traits: TTS for Kokoro, NeMo for reading numbers and dates;
        // speaker diarization is left out.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.6",
                 traits: ["NemoTextProcessing", "TTS"]),
    ],
    targets: [
        .target(name: "AudiobookCore",
                dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "AudioApp", dependencies: ["AudiobookCore"]),
        .testTarget(name: "AudiobookCoreTests", dependencies: ["AudiobookCore"],
                    resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
