// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KokoroSpike",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.7.0"),
    ],
    targets: [
        .executableTarget(
            name: "KokoroSpike",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/KokoroSpike"
        )
    ]
)
