import Foundation
import Testing
@testable import AudiobookCore

@Suite("BookStorageUsage")
struct BookStorageUsageTests {
    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
    }

    @Test("Audio, app data and render cache are measured from their own places")
    func measure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let books = root.appendingPathComponent("Books", isDirectory: true)
        let output = root.appendingPathComponent("Output/My Book", isDirectory: true)
        let bookID = UUID(), otherID = UUID(), chapterID = UUID()
        let store = RenderStore(booksDirectory: books)

        try write(50_000, to: store.bookDirectory(bookID).appendingPathComponent("original.pdf"))
        try write(2_000, to: store.planURL(bookID))
        try write(40_000, to: store.paragraphURL(bookID, chapterID: chapterID, index: 0))
        try write(40_000, to: store.paragraphURL(bookID, chapterID: chapterID, index: 1))
        try write(999_000, to: store.bookDirectory(otherID).appendingPathComponent("original.pdf"))
        let one = output.appendingPathComponent("01 - One.m4a")
        let two = output.appendingPathComponent("02 - Two.m4a")
        try write(300_000, to: one)
        try write(200_000, to: two)
        try write(700_000, to: output.appendingPathComponent("03 - Not ready.m4a"))

        let usage = BookStorageUsage.measure(booksDirectory: books, bookID: bookID, chapterFiles: [one, two])

        #expect(usage.audio.files == 2)
        #expect(usage.audio.bytes >= 500_000 && usage.audio.bytes < 700_000)
        #expect(usage.appData.files == 4)
        #expect(usage.appData.bytes >= 132_000 && usage.appData.bytes < 999_000)
        #expect(usage.renderCache.files == 2)
        #expect(usage.renderCache.bytes >= 80_000 && usage.renderCache.bytes <= usage.appData.bytes)
    }

    @Test("A book with no folder and no finished chapters measures as zero")
    func empty() {
        let books = FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID().uuidString)")
        let usage = BookStorageUsage.measure(booksDirectory: books, bookID: UUID(), chapterFiles: [])
        #expect(usage == BookStorageUsage(audio: .zero, appData: .zero, renderCache: .zero))
    }
}
