// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudioApp",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AudiobookCore", targets: ["AudiobookCore"]),
        .executable(name: "AudioApp", targets: ["AudioApp"]),
    ],
    targets: [
        .target(name: "AudiobookCore"),
        .executableTarget(name: "AudioApp", dependencies: ["AudiobookCore"]),
        .testTarget(name: "AudiobookCoreTests", dependencies: ["AudiobookCore"],
                    resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
