// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PDFSpike",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "PDFSpike"),
        .executableTarget(name: "MakeFixtures"),
    ]
)
