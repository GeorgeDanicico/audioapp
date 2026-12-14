import Foundation
import Testing
@testable import AudiobookCore

@Suite("DiskUsage")
struct DiskUsageTests {
    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func write(_ bytes: Int, to url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    @Test("A missing folder measures as zero")
    func missingFolder() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        #expect(DiskUsage.measure(url) == .zero)
    }

    @Test("A folder counts every regular file in subfolders, hidden ones included")
    func folder() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(10_000, to: root.appendingPathComponent("a.bin"))
        try write(20_000, to: root.appendingPathComponent("sub/b.bin"))
        try write(5_000, to: root.appendingPathComponent(".hidden"))

        let usage = DiskUsage.measure(root)
        #expect(usage.files == 3)
        #expect(usage.bytes >= 35_000)
        #expect(usage.bytes < 35_000 + 3 * 64 * 1024)  // at most a little block rounding per file
    }

    @Test("Listed files skip missing ones, folders and duplicates")
    func files() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try write(10_000, to: root.appendingPathComponent("01 - One.m4a"))
        let b = try write(30_000, to: root.appendingPathComponent("02 - Two.m4a"))
        let missing = root.appendingPathComponent("03 - Gone.m4a")

        let usage = DiskUsage.measure(files: [a, b, a, missing, root])
        #expect(usage.files == 2)
        #expect(usage.bytes == DiskUsage.measure(files: [a]).bytes + DiskUsage.measure(files: [b]).bytes)
        #expect(usage.bytes >= 40_000)
    }
}
