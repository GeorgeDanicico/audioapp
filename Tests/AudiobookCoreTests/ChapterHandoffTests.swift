import Testing
import Foundation
@testable import AudiobookCore

private func pos(_ p: Int, _ l: Int = 0) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }

@Suite struct ChapterHandoffTests {
    @Test func decodesOldJSONWithoutNewFields() throws {
        let json = """
        {"id":"11111111-2222-3333-4444-555555555555","order":2,"title":"Old","startPage":3,"endPage":5,
         "isIncluded":true,"kindRaw":"body","renderStateRaw":"pending","duration":0}
        """
        let c = try JSONDecoder().decode(Chapter.self, from: Data(json.utf8))
        #expect(c.start == pos(3))
        #expect(c.end == pos(6))
        #expect(c.headingLines == 0)
        #expect(c.startPage == 3)
        #expect(c.endPage == 5)
        #expect(c.title == "Old")
    }

    @Test func roundTripsNewChapter() throws {
        let c = Chapter(order: 1, title: "New", start: pos(2, 4), end: pos(5, 7), headingLines: 2,
                        isIncluded: false, kind: .back)
        let back = try JSONDecoder().decode(Chapter.self, from: JSONEncoder().encode(c))
        #expect(back == c)
        #expect(back.headingLines == 2)
    }

    @Test func pagesAreComputed() {
        let mid = Chapter(order: 0, title: "a", start: pos(2, 4), end: pos(5, 7))
        #expect(mid.startPage == 2 && mid.endPage == 5)
        let topOfPage = Chapter(order: 0, title: "a", start: pos(2, 4), end: pos(5, 0))
        #expect(topOfPage.endPage == 4)
        let tiny = Chapter(order: 0, title: "a", start: pos(2, 4), end: pos(2, 9))
        #expect(tiny.endPage == 2)
        let legacy = Chapter(order: 0, title: "a", startPage: 0, endPage: 3)
        #expect(legacy.startPage == 0 && legacy.endPage == 3)
    }

    @Test func rangeAndDetectedConversion() {
        let c = Chapter(order: 0, title: "a", start: pos(1, 2), end: pos(3, 0), headingLines: 2)
        #expect(c.range == ChapterRange(chapterID: c.id, start: pos(1, 2), end: pos(3, 0), headingLines: 2))

        let body = DetectedChapter(title: "One", kind: .body, start: pos(0), end: pos(2), headingLines: 1, match: .exact)
        let back = DetectedChapter(title: "Index", kind: .back, start: pos(2), end: pos(3), headingLines: 1, match: .exact)
        let a = Chapter(order: 0, detected: body)
        let b = Chapter(order: 1, detected: back)
        #expect(a.isIncluded && a.kind == .body && a.start == pos(0) && a.end == pos(2) && a.headingLines == 1)
        #expect(!b.isIncluded && b.kind == .back)
    }

    @Test func documentSavedAtImportAndLoadedBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = BookImporter(booksDirectory: dir)
        let id = UUID()
        let book = try PDFIngestor(importer: importer).ingest(Fixture.noOutline.url, bookID: id)
        #expect(FileManager.default.fileExists(atPath: importer.documentURL(bookID: id).path))
        #expect(importer.documentURL(bookID: id).lastPathComponent == "document.json")
        #expect(try importer.loadDocument(bookID: id) == book.document)
    }

    @Test func cleanerStubReturnsTextAfterHeading() {
        let doc = DocumentBuilder.document(pages: [["Chapter 1", "first line", "second line"], ["third line", "Chapter 2"]])
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(1, 1), headingLines: 1)
        let out = TextCleaner.clean(document: doc, range: r)
        #expect(out.chapterID == r.chapterID)
        #expect(out.text == "first line second line third line")
        #expect(out.paragraphs.count == 1)
        #expect(out.paragraphs[0].text == out.text)
    }
}
