import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

@Suite struct ChapterDetectionEndToEndTests {
    private func detect(_ fixture: Fixture) throws -> (ExtractedDocument, DetectionResult) {
        let pdf = try #require(PDFDocument(url: fixture.url))
        let doc = LineExtractor().extract(pdf)
        return (doc, ChapterDetector.default.detect(doc))
    }

    /// Every line of the book is covered exactly once by contiguous chapters.
    private func expectCoversBook(_ result: DetectionResult, _ doc: ExtractedDocument) {
        let endOfBook = TextPosition(pageIndex: doc.pages.count, lineIndex: 0)
        #expect(result.chapters.first?.start == TextPosition(pageIndex: 0, lineIndex: 0))
        for (a, b) in zip(result.chapters, result.chapters.dropFirst()) { #expect(a.end == b.start) }
        #expect(result.chapters.last?.end == endOfBook)
    }

    @Test func tocOffsetGivesExpectedList() throws {
        let url = try #require(Fixture.tocOffset.expectedJSONURL)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let sections = try #require(root["sections"] as? [[String: Any]])
        let (doc, result) = try detect(.tocOffset)

        #expect(result.method == .tableOfContents)
        #expect(result.tocPages == (root["tocPages"] as? [Int]))
        #expect(result.pageOffset == (root["pageOffset"] as? Int))
        #expect(result.chapters.count == sections.count)
        for (c, s) in zip(result.chapters, sections) {
            let st = try #require(s["start"] as? [String: Int])
            let title = s["title"] as! String
            #expect(c.title == title)
            #expect(c.kind.rawValue == (s["kind"] as! String), "\(title) kind")
            #expect(c.start == TextPosition(pageIndex: st["pageIndex"]!, lineIndex: st["lineIndex"]!), "\(title) start")
            #expect(c.headingLines == (s["headingLines"] as! Int), "\(title) headingLines")
        }
        for (a, b) in zip(result.chapters, result.chapters.dropFirst()) { #expect(a.end == b.start) }
        #expect(result.chapters.last?.end == TextPosition(pageIndex: doc.pages.count, lineIndex: 0))
        // Front and back matter are excluded by default; the chapters are not.
        let included = result.chapters.filter { !KindClassifier.isExcludedByDefault($0.kind) }
        #expect(included.map(\.title) == result.chapters.dropFirst().prefix(7).map(\.title))
        #expect(result.chapters.filter { KindClassifier.isExcludedByDefault($0.kind) }.map(\.title)
                == ["Front matter", "Notes", "Index"])
    }

    @Test(arguments: [Fixture.noOutline, .metadata])
    func fixturesWithoutContentsFallBackToFixedChunks(_ fixture: Fixture) throws {
        let (doc, result) = try detect(fixture)
        #expect(result.method == .fixedChunks)
        #expect(result.tocPages.isEmpty && result.pageOffset == nil)
        #expect(!result.chapters.isEmpty)
        expectCoversBook(result, doc)
        #expect(result.chapters.allSatisfy { $0.start < $0.end })
    }

    /// with-outline.pdf has a PDF outline and also a printed contents on page 3 with offset -1.
    /// Bookmarks go first since task 13 (this test used to expect the contents strategy): the outline gives
    /// the same chapter starts, plus its own front-matter entries.
    @Test func withOutlineUsesItsBookmarks() throws {
        let (doc, result) = try detect(.withOutline)
        #expect(result.method == .outline)
        #expect(result.chapters.map(\.title) == ["Title Page", "Contents", "Introduction", "Book One", "Book Two",
                                                  "Book Three", "Book Four", "Notes", "Index"])
        #expect(result.chapters.map(\.kind) == [.front, .front] + Array(repeating: .body, count: 5) + [.back, .back])
        // "The Meditations" and "Book One" point at the same spot: the later bookmark wins.
        #expect(result.warnings.contains { $0.contains("The Meditations") })
        expectCoversBook(result, doc)

        let contents = ChapterDetector(strategies: [TOCStrategy(), FixedChunkStrategy()]).detect(doc)
        let byTitle = Dictionary(contents.chapters.map { ($0.title, $0.start) }, uniquingKeysWith: { a, _ in a })
        for c in result.chapters.dropFirst(2) { #expect(byTitle[c.title] == c.start, "\(c.title)") }
    }

    /// The same file read through its printed contents only.
    @Test func withOutlineUsesItsPrintedContents() throws {
        let pdf = try #require(PDFDocument(url: Fixture.withOutline.url))
        let doc = LineExtractor().extract(pdf)
        let result = ChapterDetector(strategies: [TOCStrategy(), FixedChunkStrategy()]).detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.tocPages == [2])
        #expect(result.pageOffset == -1)
        #expect(result.chapters.map(\.title) == ["Front matter", "Introduction", "Book One", "Book Two",
                                                  "Book Three", "Book Four", "Notes", "Index"])
        #expect(result.chapters.map(\.kind) == [.front] + Array(repeating: .body, count: 5) + [.back, .back])
        #expect(result.chapters.dropFirst().allSatisfy { $0.match == .exact })
        expectCoversBook(result, doc)
    }

    // MARK: - Synthetic books

    private static let filler = Line(String(repeating: "lorem ipsum dolor sit amet ", count: 4))
    private static func body(_ n: Int = 6) -> [Line] { Array(repeating: filler, count: n) }
    private static func heading(_ t: String) -> Line { Line(t).heading(size: 20).bold }

    @Test func noContentsFallsBackToFixedChunks() {
        let pages = (0..<5).map { _ in Self.body() }
        let doc = DocumentBuilder.document(pages: pages)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .fixedChunks)
        expectCoversBook(result, doc)
    }

    @Test func mostlyUnmatchedContentsFallsBackToFixedChunks() {
        // Four entries, none of whose headings exist in the body.
        let toc: [Line] = ["Contents", "Alpha ........ 1", "Bravo ........ 2", "Charlie ........ 3", "Delta ........ 4"]
        let pages = [toc] + (0..<4).map { _ in Self.body() }
        let doc = DocumentBuilder.document(pages: pages)
        #expect(TOCLocator().locate(in: doc) == [0])
        #expect(TOCStrategy().findStarts(in: doc) == nil)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .fixedChunks)
        expectCoversBook(result, doc)
    }

    @Test func matchedContentsGivesChaptersAndKeepsPartsWithChapters() {
        let toc: [Line] = ["Contents",
                           "Part One ........ 1",
                           Line("Alpha ........ 1").indented(by: 20),
                           Line("Bravo ........ 2").indented(by: 20),
                           "Part Two ........ 3",
                           Line("Charlie ........ 3").indented(by: 20),
                           Line("Delta ........ 4").indented(by: 20),
                           Line("A section ........ 4").indented(by: 40)]
        let pages: [[Line]] = [
            toc,
            [Self.heading("Part One")] + [Self.heading("Alpha")] + Self.body(),
            [Self.heading("Bravo")] + Self.body(),
            [Self.heading("Part Two")] + [Self.heading("Charlie")] + Self.body(),
            [Self.heading("Delta")] + Self.body() + [Self.heading("A section")] + Self.body(),
        ]
        let doc = DocumentBuilder.document(pages: pages)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.tocPages == [0])
        // Parts are heading-only and merge into the next chapter; level-2 "A section" is dropped.
        #expect(result.chapters.map(\.title) == ["Front matter", "Alpha", "Bravo", "Charlie", "Delta"])
        // "Part One" / "Part Two" heading lines were merged into Alpha / Charlie.
        #expect(result.chapters[1].headingLines == 2 && result.chapters[3].headingLines == 2)
        expectCoversBook(result, doc)
    }

    @Test func levelPolicy() {
        func e(_ t: String, _ l: Int) -> TOCEntry { TOCEntry(title: t, level: l) }
        #expect(TOCStrategy.keptRanks([e("Part I", 0), e("A", 1), e("B", 1)]) == [0, 1])
        #expect(TOCStrategy.keptRanks([e("A", 0), e("a1", 1), e("B", 0)]) == [0])
        #expect(TOCStrategy.keptRanks([e("A", 0), e("B", 0)]) == [0])
        #expect(TOCStrategy.keptRanks([e("Part I", 0), e("Part II", 0)]) == [0])
    }

    // MARK: - Level policy regressions

    private static func tocLine(_ title: String, _ page: Int, indent: Double = 0) -> Line {
        Line("\(title) ........ \(page)").indented(by: indent)
    }

    /// Pages 1-3 front, then `parts`: each part heading on its own page, chapters 6 pages apart, offset 0.
    private func partsBook(_ parts: [String], chapters: [[String]]) -> (ExtractedDocument, [String]) {
        var toc: [Line] = ["Contents"]
        var overrides: [Int: [Line]] = [:]
        var page = 1
        var titles: [String] = []
        for (part, chs) in zip(parts, chapters) {
            toc.append(Self.tocLine(part, page)); overrides[page] = [Self.heading(part)]; page += 1
            for ch in chs {
                toc.append(Self.tocLine(ch, page, indent: 20)); overrides[page] = [Self.heading(ch)] + Self.body(12)
                titles.append(ch); page += 6
            }
        }
        let pages = (0..<page).map { $0 == 0 ? toc : overrides[$0] ?? Self.body(12) }
        return (DocumentBuilder.document(pages: pages), titles)
    }

    @Test(arguments: [["One: Fear", "Two: Hope"], ["I. The Call", "II. The Road"], ["FEAR", "HOPE"]])
    func chaptersUnderPartsAreNotSwallowed(_ parts: [String]) {
        let (doc, chapters) = partsBook(parts, chapters: [["Alpha", "Bravo", "Charlie"], ["Delta", "Echo", "Foxtrot"]])
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.chapters.map(\.title) == ["Front matter"] + chapters)
        expectCoversBook(result, doc)
    }

    @Test func prefaceWithIndentedChaptersUnderIt() {
        let toc: [Line] = ["Contents", Self.tocLine("Preface", 1), Self.tocLine("Alpha", 8, indent: 20),
                           Self.tocLine("Bravo", 15, indent: 20)]
        var pages: [[Line]] = (0..<20).map { _ in Self.body(12) }
        pages[0] = toc
        pages[1] = [Self.heading("Preface")] + Self.body(12)
        pages[8] = [Self.heading("Alpha")] + Self.body(12)
        pages[15] = [Self.heading("Bravo")] + Self.body(12)
        let doc = DocumentBuilder.document(pages: pages)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.chapters.map(\.title) == ["Front matter", "Preface", "Alpha", "Bravo"])
    }

    @Test func twoPageContentsWithShiftedIndentsKeepsPartsAndChapters() {
        let page1: [Line] = ["Contents", Self.tocLine("Part One", 2), Self.tocLine("Alpha", 2, indent: 20),
                             Self.tocLine("Bravo", 4, indent: 20)]
        let page2: [Line] = [Self.tocLine("Part Two", 6, indent: 8), Self.tocLine("Charlie", 6, indent: 28),
                             Self.tocLine("Delta", 8, indent: 28)]
        var pages: [[Line]] = (0..<10).map { _ in Self.body(12) }
        pages[0] = page1; pages[1] = page2
        pages[2] = [Self.heading("Part One"), Self.heading("Alpha")] + Self.body(12)
        pages[4] = [Self.heading("Bravo")] + Self.body(12)
        pages[6] = [Self.heading("Part Two"), Self.heading("Charlie")] + Self.body(12)
        pages[8] = [Self.heading("Delta")] + Self.body(12)
        let doc = DocumentBuilder.document(pages: pages)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.tocPages == [0, 1])
        #expect(result.chapters.map(\.title) == ["Front matter", "Alpha", "Bravo", "Charlie", "Delta"])
    }

    @Test func tooFewKeptEntriesKeepsEveryLevelAndDroppedLevelsWarn() throws {
        // "Preface" with two chapters one page apart: rank 1 does not look like chapters, but keeping
        // rank 0 alone would leave a single entry, so all levels are kept.
        let toc: [Line] = ["Contents", Self.tocLine("Preface", 1), Self.tocLine("Alpha", 2, indent: 20),
                           Self.tocLine("Bravo", 3, indent: 20)]
        var pages: [[Line]] = (0..<6).map { _ in Self.body(12) }
        pages[0] = toc
        for (p, t) in [(1, "Preface"), (2, "Alpha"), (3, "Bravo")] { pages[p] = [Self.heading(t)] + Self.body(12) }
        let doc = DocumentBuilder.document(pages: pages)
        let found = try #require(TOCStrategy().findStarts(in: doc))
        #expect(found.starts.map(\.title) == ["Preface", "Alpha", "Bravo"])

        // Sections inside chapters are dropped, with a warning.
        let toc2: [Line] = ["Contents", Self.tocLine("Alpha", 1), Self.tocLine("Section a", 2, indent: 20),
                            Self.tocLine("Bravo", 3), Self.tocLine("Charlie", 4)]
        var pages2: [[Line]] = (0..<6).map { _ in Self.body(12) }
        pages2[0] = toc2
        for (p, t) in [(1, "Alpha"), (2, "Section a"), (3, "Bravo"), (4, "Charlie")] { pages2[p] = [Self.heading(t)] + Self.body(12) }
        let found2 = try #require(TOCStrategy().findStarts(in: DocumentBuilder.document(pages: pages2)))
        #expect(found2.starts.map(\.title) == ["Alpha", "Bravo", "Charlie"])
        #expect(found2.warnings.contains { $0.contains("deeper") })
    }

    @Test func chaptersWithWidelySpacedSectionsStayChapters() {
        // 10 chapters, each with 2 sections 6 pages apart: the sections must not become the chapters.
        var toc: [Line] = ["Contents"]
        var pages: [[Line]] = [[]]
        var expected = ["Front matter"]
        for i in 1...10 {
            let title = "Topic \(i)"
            toc.append(Self.tocLine(title, pages.count))
            pages.append([Self.heading(title)] + Self.body(12)); expected.append(title)
            for k in 1...2 {
                toc.append(Self.tocLine("Detail \(i)\(k)", pages.count + 5, indent: 20))
                pages.append(contentsOf: Array(repeating: Self.body(12), count: 5))
                pages.append([Self.heading("Detail \(i)\(k)")] + Self.body(12))
            }
        }
        pages[0] = toc
        let result = ChapterDetector.default.detect(DocumentBuilder.document(pages: pages))
        #expect(result.method == .tableOfContents)
        #expect(result.chapters.map(\.title) == expected)
    }
}
