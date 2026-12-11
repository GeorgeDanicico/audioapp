import FluidAudio
import Foundation

/// The Kokoro download as Settings shows it: how large it is on this Mac, and how far it has come.
///
/// FluidAudio fetches different files for each route, so there is one size per route. The sizes are the
/// sums of the files FluidAudio 0.18.6 pins for English; add them up again when its version changes.
public enum KokoroDownload {
    /// Where the model runs. FluidAudio chooses it from the macOS version.
    public enum Route: Sendable, CaseIterable {
        /// macOS 26: a part of the work goes to the GPU.
        case gpu
        /// macOS 27 and later: the Neural Engine and the CPU only.
        case neuralEngine

        /// The route `KokoroEngine` uses on this Mac (the same rule as in FluidAudio).
        public static var current: Route {
            KokoroAneComputeUnits.default.tail == .cpuAndGPU ? .gpu : .neuralEngine
        }

        /// Size of the complete download, with one voice.
        public var downloadBytes: Int64 {
            switch self {
            case .gpu: 437_000_000
            case .neuralEngine: 711_000_000
            }
        }
    }

    /// What the model folder holds.
    public struct FolderSize: Sendable, Equatable {
        /// Disk space of everything in the folder.
        public var onDisk: Int64 = 0
        /// Size of the downloaded files, without those made on this Mac.
        public var downloaded: Int64 = 0

        public init(onDisk: Int64 = 0, downloaded: Int64 = 0) {
            self.onDisk = onDisk
            self.downloaded = downloaded
        }
    }

    /// The pronunciation files (12 MB). They are fetched last, after the model is compiled.
    static let pronunciationBytes: Int64 = 12_100_000

    /// 0..<1 while the model files download, nil when they are all here and only compiling or loading
    /// is left. The pronunciation files come after the compile step, so they do not hold the bar back.
    public static func fraction(downloaded: Int64, route: Route = .current) -> Double? {
        let modelBytes = route.downloadBytes - pronunciationBytes
        guard downloaded < modelBytes else { return nil }
        return Double(max(downloaded, 0)) / Double(modelBytes)
    }

    /// Measures the model folder. Core ML compiles each `X.mlpackage` into an `X.mlmodelc` beside it, which
    /// almost doubles the folder, so those do not count as downloaded. A `.mlmodelc` without a package was
    /// downloaded as it is.
    public static func measure(_ folder: URL) -> FolderSize {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                                                          options: [], errorHandler: { _, _ in true }) else {
            return FolderSize()
        }
        var size = FolderSize()
        for case let url as URL in walker {
            if isCompiledHere(url) {
                size.onDisk += measure(url).onDisk
                walker.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            size.onDisk += Int64(values.totalFileAllocatedSize ?? 0)
            // FluidAudio writes a faster copy of the lexicon as `<name>.derived-<hash>.bin`.
            if !url.lastPathComponent.contains(".derived-") { size.downloaded += Int64(values.fileSize ?? 0) }
        }
        return size
    }

    /// True for `X.mlmodelc`, and for `X.mlmodelc.<uuid>` while it is written, when `X.mlpackage` is beside it.
    private static func isCompiledHere(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard let suffix = name.range(of: ".mlmodelc") else { return false }
        let package = url.deletingLastPathComponent().appendingPathComponent(name[..<suffix.lowerBound] + ".mlpackage")
        return FileManager.default.fileExists(atPath: package.path)
    }
}
