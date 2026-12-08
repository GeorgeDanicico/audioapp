import Foundation
import Testing
@testable import AudiobookCore

@Suite("Stable chapter ids")
struct StableChapterIDTests {
    private let bookID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    private func chapter(start: (Int, Int) = (3, 2), end: (Int, Int) = (7, 0), headingLines: Int = 2,
                         title: String = "Chapter") -> DetectedChapter {
        DetectedChapter(title: title, start: TextPosition(pageIndex: start.0, lineIndex: start.1),
                        end: TextPosition(pageIndex: end.0, lineIndex: end.1), headingLines: headingLines,
                        match: .exact)
    }

    @Test("The derivation is pinned: saved render state and positions are keyed by it")
    func pinnedValue() {
        #expect(chapter().stableID(bookID: bookID) == UUID(uuidString: "A531B6FF-A711-563D-8A76-673A93FA9BC9"))
    }

    @Test("Version 5 layout")
    func versionAndVariant() {
        let id = chapter().stableID(bookID: bookID).uuid
        #expect(id.6 >> 4 == 5)
        #expect(id.8 >> 6 == 0b10)
    }

    @Test("Depends on the book, the range and the heading lines, not on the title")
    func inputs() {
        let base = chapter().stableID(bookID: bookID)
        #expect(chapter(title: "Renamed").stableID(bookID: bookID) == base)
        #expect(chapter().stableID(bookID: UUID()) != base)
        #expect(chapter(start: (3, 3)).stableID(bookID: bookID) != base)
        #expect(chapter(end: (8, 0)).stableID(bookID: bookID) != base)
        #expect(chapter(headingLines: 1).stableID(bookID: bookID) != base)
    }

    @Test("A detection result maps every chapter in order")
    func resultIDs() {
        let chapters = [chapter(start: (0, 0), end: (3, 2)), chapter()]
        let result = DetectionResult(chapters: chapters, method: .fixedChunks)
        #expect(result.chapterIDs(bookID: bookID) == chapters.map { $0.stableID(bookID: bookID) })
    }
}

@Suite("Chapter helpers")
struct ChapterHelperTests {
    @Test("A detected chapter's end page matches Chapter.endPage")
    func endPage() {
        for (end, expected) in [((5, 0), 4), ((5, 3), 5), ((2, 0), 2)] {
            let detected = DetectedChapter(title: "C", start: TextPosition(pageIndex: 2, lineIndex: 1),
                                           end: TextPosition(pageIndex: end.0, lineIndex: end.1), match: .exact)
            #expect(detected.endPage == expected)
            #expect(Chapter(order: 0, detected: detected).endPage == expected)
        }
    }

    @Test("Render status flags")
    func statusFlags() {
        let url = URL(fileURLWithPath: "/tmp/a.m4a")
        let all: [ChapterRenderStatus] = [.queued, .rendering(progress: 0.5), .ready(fileURL: url, duration: 1),
                                          .failed(message: "x")]
        #expect(all.map(\.isActive) == [true, true, false, false])
        #expect(all.map(\.isRendering) == [false, true, false, false])
        #expect(all.map(\.isFinished) == [false, false, true, false])
    }
}

@Suite("JSONFile")
struct JSONFileTests {
    @Test("Writes create the parent folder, and unreadable files read as nil")
    func readWrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("json-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a/b/value.json")
        try JSONFile.write(["x": 1], to: url)
        #expect(try JSONFile.read([String: Int].self, from: url) == ["x": 1])
        #expect(JSONFile.readIfPresent([String: Int].self, from: root.appendingPathComponent("missing.json")) == nil)
        try Data("{ broken".utf8).write(to: url)
        #expect(JSONFile.readIfPresent([String: Int].self, from: url) == nil)
    }
}
