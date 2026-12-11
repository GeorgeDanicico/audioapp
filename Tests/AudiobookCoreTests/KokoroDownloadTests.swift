import Foundation
import Testing
@testable import AudiobookCore

@Suite struct KokoroDownloadTests {
    @Test func routeFollowsTheMacOSVersion() {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #expect(KokoroDownload.Route.current == (major >= 27 ? .neuralEngine : .gpu))
    }

    @Test func eachRouteHasItsOwnSize() {
        #expect(KokoroDownload.Route.gpu.downloadBytes == 437_000_000)
        #expect(KokoroDownload.Route.neuralEngine.downloadBytes == 711_000_000)
    }

    /// The exact file sizes of both routes: the bar is full when the last model file arrives, not before.
    @Test(arguments: [(KokoroDownload.Route.gpu, Int64(425_331_682)), (.neuralEngine, 699_270_675)])
    func barFillsWhenTheModelFilesAreHere(route: KokoroDownload.Route, modelBytes: Int64) throws {
        #expect(KokoroDownload.fraction(downloaded: 0, route: route) == 0)
        #expect(KokoroDownload.fraction(downloaded: modelBytes, route: route) == nil)
        // The voice (0.5 MB) is the last one before the compile step.
        let last = try #require(KokoroDownload.fraction(downloaded: modelBytes - 522_240, route: route))
        #expect(last > 0.99 && last < 1)
        #expect(KokoroDownload.fraction(downloaded: route.downloadBytes, route: route) == nil)
    }

    @Test func filesMadeOnThisMacAreNotDownloaded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroDownload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ path: String, _ bytes: Int) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
        }
        try write("en/base/Albert.mlpackage/Data/weights/weight.bin", 10_000)
        try write("en/base/Tail_v2.mlmodelc/weights/weight.bin", 2_000)  // published compiled, no package
        try write("kokoro/lexicon.json", 300)
        let downloaded = KokoroDownload.measure(folder)
        #expect(downloaded.downloaded == 12_300)
        #expect(downloaded.onDisk >= 12_300)

        try write("en/base/Albert.mlmodelc/weights/weight.bin", 10_000)
        try write("en/base/Albert.mlmodelc.1B9D/weights/weight.bin", 10_000)  // still being written
        try write("kokoro/lexicon.derived-6b36.bin", 5_000)
        let compiled = KokoroDownload.measure(folder)
        #expect(compiled.downloaded == 12_300)
        #expect(compiled.onDisk >= downloaded.onDisk + 25_000)
    }

    @Test func missingFolderIsEmpty() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        #expect(KokoroDownload.measure(folder) == KokoroDownload.FolderSize())
    }
}
