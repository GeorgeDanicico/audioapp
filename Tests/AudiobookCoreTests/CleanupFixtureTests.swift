import Testing
import Foundation
@testable import AudiobookCore

/// cleanup.pdf: files load, and chapter 2 cleans to exactly cleanup.expected.txt.
@Suite struct CleanupFixtureTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-fixture-\(UUID())")

    @Test func fixtureIngestsWithExpectedPageCount() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = try #require(Fixture.cleanup.expectedJSONURL)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
        let pages = try #require(root["pages"] as? Int)
        #expect(pages >= 8)
        #expect(root["chapter2Title"] as? String == "The Common Good")
        #expect(root["chapter2StartPage"] as? Int == 6)

        let book = try PDFIngestor(importer: BookImporter(booksDirectory: dir)).ingest(Fixture.cleanup.url)
        #expect(book.document.pages.count == pages)
        #expect(book.document.bodyFontSize == 12)
    }

    @Test func expectedTextIsNonEmpty() throws {
        let url = try #require(Fixture.cleanup.expectedTextURL)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(text.contains("\n\n"))
    }

    // MARK: End to end

    private func chapter2Range(_ doc: ExtractedDocument) throws -> ChapterRange {
        let json = try #require(Fixture.cleanup.expectedJSONURL)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
        let start = try #require(root["chapter2StartPage"] as? Int)
        let end = try #require(root["chapter2EndPage"] as? Int)
        // Locate the heading line on the start page.
        let heading = doc.pages[start].lines.firstIndex { $0.text.contains("The Common Good") && $0.fontSize > doc.bodyFontSize }
        let line = try #require(heading)
        let endPos = end + 1 < doc.pages.count ? TextPosition(pageIndex: end + 1, lineIndex: 0)
            : TextPosition(pageIndex: end, lineIndex: doc.pages[end].lines.count)
        return ChapterRange(chapterID: UUID(), start: TextPosition(pageIndex: start, lineIndex: line), end: endPos, headingLines: 1)
    }

    @Test func chapter2MatchesExpectedText() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let book = try PDFIngestor(importer: BookImporter(booksDirectory: dir)).ingest(Fixture.cleanup.url)
        let range = try chapter2Range(book.document)
        let out = TextCleaner.clean(document: book.document, range: range, language: "en")
        let expected = try String(contentsOf: try #require(Fixture.cleanup.expectedTextURL), encoding: .utf8)
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        #expect(out.title == "The Common Good")
        #expect(out.paragraphs.map(\.text) == expected)
        #expect(out.stats.paragraphs == expected.count)
        #expect(out.stats.headersRemoved > 0 && out.stats.pageNumbersRemoved > 0)
        #expect(out.stats.footnoteLinesRemoved > 0)
        #expect(out.stats.hyphensJoined > 0 && out.stats.hyphensKept > 0)
        #expect(out.stats.charactersFixed > 0)
        #expect(out.removed.count == out.stats.headersRemoved + out.stats.footersRemoved
                + out.stats.pageNumbersRemoved + out.stats.footnoteLinesRemoved)
        // Sentences are numbered 0...n-1 in order.
        #expect(out.paragraphs.flatMap(\.sentences).map(\.index) == Array(0..<out.stats.sentences))
        // Deterministic.
        #expect(TextCleaner.clean(document: book.document, range: range, language: "en") == out)
    }

    @Test func oldFixturesCleanToPlainText() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        for fx in [Fixture.withOutline, .noOutline] {
            let book = try PDFIngestor(importer: BookImporter(booksDirectory: dir)).ingest(fx.url)
            let chapters = ChapterDetector().detect(book.document).chapters
            #expect(!chapters.isEmpty)
            for ch in chapters {
                let range = ChapterRange(chapterID: UUID(), start: ch.start, end: ch.end, headingLines: ch.headingLines)
                let out = TextCleaner.clean(document: book.document, range: range, language: "en")
                print("[\(fx.rawValue)] \(ch.title): \(out.stats.summary)")
                if ch.title == "Book One" {
                    #expect(out.text.hasPrefix("From my grandfather Verus I learned good morals"))
                    #expect(out.stats.footnoteLinesRemoved > 0 && out.stats.hyphensJoined == 1)
                }
                if fx == .noOutline {
                    #expect(out.stats.headersRemoved >= 1 && out.stats.pageNumbersRemoved >= 1)
                    #expect(out.text.contains("What I Owe to Others From my grandfather Verus"))
                }
                #expect(out.text.range(of: #"[\u00B9\u00B2\u00B3\u2070-\u2079]"#, options: .regularExpression) == nil)
                #expect(!out.paragraphs.isEmpty, "\(fx.rawValue) \(ch.title)")
                for para in out.paragraphs {
                    #expect(!para.text.contains("\u{FB01}") && !para.text.contains("\u{00AD}"))
                    #expect(!para.text.contains("  "))
                    #expect(para.text.range(of: #"^\d{1,3}$"#, options: .regularExpression) == nil)
                }
            }
        }
    }

    // MARK: Persistence

    @Test func layoutIsSavedAtImportAndLoads() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = BookImporter(booksDirectory: dir)
        let id = UUID()
        let book = try PDFIngestor(importer: importer).ingest(Fixture.cleanup.url, bookID: id)
        #expect(importer.layoutURL(bookID: id).lastPathComponent == "layout.json")
        #expect(importer.loadLayout(bookID: id) == LayoutProfiler().profile(book.document))
    }

    @Test func missingLayoutIsProfiledAndSaved() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = BookImporter(booksDirectory: dir)
        let id = UUID()
        let doc = DocumentBuilder.document(pages: [["a b c"], ["d e f"]])
        #expect(importer.loadLayout(bookID: id) == nil)
        let layout = importer.layout(for: doc, bookID: id)
        #expect(layout == LayoutProfiler().profile(doc))
        #expect(importer.loadLayout(bookID: id) == layout)
    }

    @Test func cleanedChapterCacheRoundTripsAndInvalidatesOnRangeChange() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = BookImporter(booksDirectory: dir)
        let id = UUID()
        let doc = DocumentBuilder.document(pages: [["Chapter 1", "first line", "second line"], ["third line"]])
        let range = ChapterRange(chapterID: UUID(), start: TextPosition(pageIndex: 0, lineIndex: 0),
                                 end: TextPosition(pageIndex: 1, lineIndex: 1), headingLines: 1)
        #expect(importer.loadCleanedChapter(bookID: id, range: range) == nil)
        let out = importer.cleanedChapter(document: doc, range: range, bookID: id)
        #expect(importer.cleanedChapterURL(bookID: id, chapterID: range.chapterID).path.hasSuffix("/chapters/\(range.chapterID.uuidString).clean.json"))
        #expect(importer.loadCleanedChapter(bookID: id, range: range) == out)
        #expect(importer.loadLayout(bookID: id) != nil)
        var moved = range
        moved.end = TextPosition(pageIndex: 1, lineIndex: 0)
        #expect(importer.loadCleanedChapter(bookID: id, range: moved) == nil)
        let again = importer.cleanedChapter(document: doc, range: moved, bookID: id)
        #expect(again.text == "first line second line")
        #expect(importer.loadCleanedChapter(bookID: id, range: moved) == again)
        #expect(importer.loadCleanedChapter(bookID: id, range: range) == nil)
    }

    @Test func cleanedChapterCacheInvalidatesOnTitleOrOptionsChange() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = BookImporter(booksDirectory: dir)
        let id = UUID()
        let doc = DocumentBuilder.document(pages: [["first line", "second line"]])
        let range = ChapterRange(chapterID: UUID(), start: TextPosition(pageIndex: 0, lineIndex: 0),
                                 end: TextPosition(pageIndex: 0, lineIndex: 2), headingLines: 0)
        let old = importer.cleanedChapter(document: doc, range: range, bookID: id, fallbackTitle: "Old Name")
        #expect(old.title == "Old Name")
        let renamed = importer.cleanedChapter(document: doc, range: range, bookID: id, fallbackTitle: "New Name")
        #expect(renamed.title == "New Name")
        let key = BookImporter.cleanedCacheKey(fallbackTitle: "New Name")
        #expect(importer.loadCleanedChapter(bookID: id, range: range, key: key) == renamed)
        #expect(importer.loadCleanedChapter(bookID: id, range: range,
                                            key: BookImporter.cleanedCacheKey(isBodyChapter: false, fallbackTitle: "New Name")) == nil)
    }

    @Test func cleanedChapterDecodesWithoutRemovedField() throws {
        let c = CleanedChapter(chapterID: UUID(), title: "T", paragraphs: [])
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any])
        json.removeValue(forKey: "removed")
        let back = try JSONDecoder().decode(CleanedChapter.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back == c)
    }

    @Test func manyRemovalsAndLongChunkWarnings() {
        let lines = (0..<6).map { LineRecord(pageIndex: 2, lineIndex: $0, rangeLocation: 0, rangeLength: 2, rawText: "x", text: "x", fontSize: 12, isBold: false) }
        let removed = (0..<2).map { RemovedLine(position: TextPosition(pageIndex: 2, lineIndex: $0), text: "x", reason: .runningHeader) }
        #expect(TextCleaner.manyRemovalWarnings(removed: removed, body: lines).isEmpty)
        #expect(TextCleaner.manyRemovalWarnings(removed: removed + [RemovedLine(position: TextPosition(pageIndex: 2, lineIndex: 2), text: "x", reason: .footnote)], body: lines).first?.contains("page 3") == true)
    }
}
