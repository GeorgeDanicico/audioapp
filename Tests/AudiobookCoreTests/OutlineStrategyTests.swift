import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

/// `OutlineStrategy` on synthetic documents that reproduce the layouts of the real test books
/// (no real text is used).
@Suite struct OutlineStrategyTests {
    private static let filler = Line(String(repeating: "lorem ipsum dolor sit amet ", count: 3))
    private func body(_ n: Int = 6) -> [Line] { Array(repeating: Self.filler, count: n) }
    private func heading(_ t: String, size: Double = 21) -> Line { Line(t).heading(size: size).bold }
    private func pos(_ p: Int, _ l: Int) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }
    private func mark(_ title: String, _ page: Int?, level: Int = 0, top: Double? = 72) -> OutlineEntry {
        OutlineEntry(title: title, level: level, pageIndex: page, top: top)
    }
    private func document(_ pages: [[Line]], outline: [OutlineEntry]?) -> ExtractedDocument {
        var doc = DocumentBuilder.document(pages: pages)
        doc.outline = outline
        return doc
    }

    /// Chapter titles drawn as full-page images (the bookmark points at a page without text, the chapter
    /// text starts on the next page), section titles drawn as images above the text, and a title-page
    /// bookmark on an image page followed by another blank page.
    @Test func imageTitlePagesStartOnTheNextPage() throws {
        let pages: [[Line]] = [
            [], [], [],                                    // cover, title page (image), blank
            ["For my family."],                            // dedication
            [Line("Introduction: A Show").bold, Line("1. Alpha").bold, Line("2. Bravo").bold],  // contents
            [Line("Plain body text starts below the image title.").at(y: 400)] + body(),        // 5 introduction
            body(),
            [],                                            // 7 chapter 1 title image
            body(), body(),                                // 8, 9
            [],                                            // 10 chapter 2 title image
            body(),                                        // 11
            [Line("1 A note about a source, with a year (2010).").at(y: 400)] + body(),          // 12 endnotes
            [Line("Publisher Ltd").at(y: 87), "Some Street", "Some Town"] + body(2),                            // 13
        ]
        let doc = document(pages, outline: [
            mark("The Book Title", 1), mark("Introduction: A Show", 5), mark("1. Alpha", 7), mark("2. Bravo", 10),
            mark("Endnotes", 12), mark("Publishing details", 13, top: 87),
        ])
        let found = try #require(OutlineStrategy().findStarts(in: doc))
        #expect(found.method == .outline)
        #expect(found.starts.map(\.title) == ["Introduction: A Show", "1. Alpha", "2. Bravo", "Endnotes", "Publishing details"])
        #expect(found.starts.map(\.position) == [pos(5, 0), pos(8, 0), pos(11, 0), pos(12, 0), pos(13, 0)])
        #expect(found.starts.allSatisfy { $0.headingLines == 0 && $0.match == .fuzzy })
        #expect(found.warnings.contains { $0.contains("The Book Title") })

        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .outline)
        #expect(result.chapters.map(\.title) == ["Front matter", "Introduction: A Show", "1. Alpha", "2. Bravo",
                                                 "Endnotes", "Publishing details"])
        #expect(result.chapters.map(\.kind) == [.front, .body, .body, .body, .back, .back])
        #expect(result.chapters[0].end == pos(5, 0))
    }

    /// Parts and chapters as two bookmark levels; the part bookmark points at the blank page before the
    /// part page; headings damaged by extraction (a ligature lost as U+0000, a heading whose text is gone,
    /// a heading split in two pieces); a title-page bookmark whose image page has no text.
    @Test func partsBlankPagesAndDamagedHeadings() throws {
        let pages: [[Line]] = [
            [], [],                                                            // cover, title page (image)
            Array(repeating: Line("Copyright line in small print, all rights reserved.").heading(size: 8.7), count: 6),
            [heading("CONTENTS", size: 16.9)] + ["Part I: DOUBT", "The Road We Fear", "This Is the Hurdle"],  // 3
            [],                                                                // 4 blank before the part page
            [heading("PART I", size: 16.9), heading("DOUBT", size: 30)] + body(), // 5 part page with introduction
            [],                                                                // 6
            [heading("\u{0}e Road We Fear")] + body(8),                        // 7 ligature lost
            [heading("\u{0}")] + body(8),                                      // 8 heading text gone
            [heading("We Answer Doubt with Reason")] + body(8),                  // 9
            [heading("Trust Is E").at(y: 72), heading("arned, Not Given").at(y: 72)] + body(8), // 10 split heading
            [heading("Afterword")] + body(8),                                  // 11
            [heading("About the Author")] + body(3),                           // 12
        ]
        let doc = document(pages, outline: [
            mark("Title Page", 1), mark("Copyright", 2, top: 74), mark("Contents", 3, top: 70),
            mark("Part I: Doubt", 4), mark("The Road We Fear . . .", 7, level: 1), mark("This Is the Hurdle", 8, level: 1),
            mark("We Answer Doubt with Reason", 9, level: 1), mark("Trust Is Earned, Not Given", 10, level: 1),
            mark("Afterword", 11), mark("About the Author", 12),
        ])
        let found = try #require(OutlineStrategy().findStarts(in: doc))
        #expect(found.starts.map(\.title) == ["Copyright", "Contents", "Part I: Doubt", "The Road We Fear . . .",
                                              "This Is the Hurdle", "We Answer Doubt with Reason",
                                              "Trust Is Earned, Not Given", "Afterword", "About the Author"])
        #expect(found.starts.map(\.position) == [pos(2, 0), pos(3, 0), pos(5, 0), pos(7, 0), pos(8, 0), pos(9, 0),
                                                 pos(10, 0), pos(11, 0), pos(12, 0)])
        #expect(found.starts.map(\.headingLines) == [0, 1, 2, 1, 1, 1, 2, 1, 1])
        #expect(found.starts.map(\.match) == [.fuzzy, .exact, .exact, .fuzzy, .fuzzy, .exact, .fuzzy, .exact, .exact])
        #expect(found.warnings.contains { $0.contains("Title Page") })

        // The part page has its own introduction, so it stays a section of its own.
        let result = ChapterDetector.default.detect(doc)
        #expect(result.chapters.map(\.title) == found.starts.map(\.title))
        #expect(result.chapters.map(\.kind) == [.front, .front] + Array(repeating: .body, count: 6) + [.back])
    }

    @Test func destinationYFindsAMidPageStart() throws {
        let page: [Line] = body(5) + [heading("Freedom").at(y: 200)] + body(6)
        let pages: [[Line]] = [body(), [heading("Alpha")] + body(), page, [heading("Omega")] + body()]
        // With a y: the line at that y. Without: the title is looked for on the whole page.
        for top in [200.0, nil] {
            let doc = document(pages, outline: [mark("Alpha", 1), mark("Freedom", 2, top: top), mark("Omega", 3)])
            let found = try #require(OutlineStrategy().findStarts(in: doc))
            #expect(found.starts.map(\.position) == [pos(1, 0), pos(2, 5), pos(3, 0)], "top \(String(describing: top))")
            #expect(found.starts[1].headingLines == 1 && found.starts[1].match == .exact)
        }
    }

    /// Second-level bookmarks titled like chapters ("Book One") under a parent that is not a "Part" are
    /// kept even when they are close together.
    @Test func chapterLikeChildrenAreKept() throws {
        let pages: [[Line]] = (0..<6).map { [heading("H\($0)")] + body() }
        let doc = document(pages, outline: [
            mark("Introduction", 0), mark("The Work", 1), mark("Book One", 1, level: 1), mark("Book Two", 2, level: 1),
            mark("Book Three", 3, level: 1), mark("Notes", 5),
        ])
        let found = try #require(OutlineStrategy().findStarts(in: doc))
        #expect(found.starts.map(\.title) == ["Introduction", "Book One", "Book Two", "Book Three", "Notes"])
    }

    @Test func unusableOutlinesAreRejected() {
        let pages: [[Line]] = (0..<10).map { [heading("H\($0)")] + body() }
        let strategy = OutlineStrategy()
        #expect(strategy.findStarts(in: document(pages, outline: nil)) == nil)
        // Too few bookmarks.
        #expect(strategy.findStarts(in: document(pages, outline: [mark("A", 1), mark("B", 5)])) == nil)
        // Page labels written by a converter.
        #expect(strategy.findStarts(in: document(pages, outline: (0..<10).map { mark("Page \($0 + 1)", $0) })) == nil)
        // Mostly out of order.
        #expect(strategy.findStarts(in: document(pages, outline: [mark("A", 8), mark("B", 2), mark("C", 1),
                                                                  mark("D", 9)])) == nil)
        // Too coarse: three bookmarks for 300 pages.
        let long: [[Line]] = (0..<300).map { _ in body(1) }
        #expect(strategy.findStarts(in: document(long, outline: [mark("A", 0), mark("B", 100), mark("C", 200)])) == nil)
        // A usable one, for contrast.
        #expect(strategy.findStarts(in: document(pages, outline: [mark("A", 1), mark("B", 4), mark("C", 7)])) != nil)
    }

    @Test func noBookmarksLeavesTheContentsStrategyInCharge() {
        let toc: [Line] = ["Contents", "Alpha ........ 1", "Bravo ........ 2", "Charlie ........ 3"]
        let pages = [toc] + ["Alpha", "Bravo", "Charlie"].map { [heading($0)] + body() }
        let result = ChapterDetector.default.detect(DocumentBuilder.document(pages: pages))
        #expect(result.method == .tableOfContents)
    }

    // MARK: - Bookmarks against the printed contents (review of task 13)

    /// 160 pages: a two-page numbered contents (pages 1-2) listing 3 parts and 24 chapters, part pages at
    /// 4, 56 and 108, each followed by 8 chapters 6 pages apart. Returns the document and the contents lines' y.
    private func partsAndChaptersBook() -> (pages: [[Line]], chapterPages: [Int]) {
        var pages: [[Line]] = (0..<160).map { _ in body(12) }
        var toc: [Line] = []
        var chapterPages: [Int] = []
        var n = 1
        for (k, part) in ["Part One", "Part Two", "Part Three"].enumerated() {
            let partPage = 4 + 52 * k
            toc.append(Line("\(part) ........ \(partPage)"))
            pages[partPage] = [heading(part)]
            for c in 0..<8 {
                let page = partPage + 1 + 6 * c
                toc.append(Line("Topic \(n) ........ \(page)").indented(by: 20))
                pages[page] = [heading("Topic \(n)")] + body(12)
                chapterPages.append(page); n += 1
            }
        }
        pages[0] = ["A Book"]
        pages[1] = [heading("Contents", size: 16)] + Array(toc.prefix(14))
        pages[2] = Array(toc.dropFirst(14))
        pages[159] = [heading("Notes")] + body(12)
        return (pages, chapterPages)
    }

    @Test(arguments: [0, 1, 2])
    func coarseBookmarksLoseToTheContents(_ variant: Int) throws {
        let (pages, chapterPages) = partsAndChaptersBook()
        let plain = ChapterDetector.default.detect(DocumentBuilder.document(pages: pages))
        #expect(plain.method == .tableOfContents && plain.chapters.count == 25)

        var outline = [mark("Part One", 4), mark("Part Two", 56), mark("Part Three", 108)]
        if variant == 1 { outline = [mark("Cover", 0), mark("Contents", 1)] + outline + [mark("Notes", 159)] }
        if variant == 2 {
            outline = outline.flatMap { [$0, mark("Topic", $0.pageIndex! + 1, level: 1)] }
            for i in outline.indices where outline[i].level == 1 {
                outline[i].title = "Topic \(chapterPages.firstIndex(of: outline[i].pageIndex!)! + 1)"
            }
        }
        let doc = document(pages, outline: outline)
        #expect(OutlineStrategy().findStarts(in: doc) != nil)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.chapters.map(\.title) == plain.chapters.map(\.title))
        #expect(result.warnings.first?.contains("table of contents was used") == true)
    }

    @Test func bookmarksPointingIntoTheContentsAreUnusable() {
        let (pages, _) = partsAndChaptersBook()
        let plain = DocumentBuilder.document(pages: pages)
        // One bookmark per contents line, at that line's y.
        var outline: [OutlineEntry] = []
        for p in [1, 2] {
            for line in plain.pages[p].lines where !TOCLocator.isContentsHeading(line.text) {
                let title = line.text.components(separatedBy: " ....")[0]
                outline.append(mark(title, p, level: title.hasPrefix("Part") ? 0 : 1, top: Double(line.bounds!.minY)))
            }
        }
        let doc = document(pages, outline: outline)
        #expect(OutlineStrategy().findStarts(in: doc) == nil)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents && result.chapters.count == 25)
    }

    @Test func genericBookmarkTitlesAreJunk() {
        let pages: [[Line]] = [["Contents", "Alpha ........ 1", "Bravo ........ 4", "Charlie ........ 7"]]
            + (1..<10).map { p in ([1: "Alpha", 4: "Bravo", 7: "Charlie"][p].map { [heading($0)] } ?? []) + body() }
        for titles in [["Bookmark 0", "Bookmark 10", "Bookmark 20", "Bookmark 30"],
                       ["Section 1", "Section 2", "Section 3", "Section 4"], ["1", "2", "3", "4"]] {
            let doc = document(pages, outline: zip(titles, [0, 1, 4, 7]).map { mark($0, $1) })
            #expect(OutlineStrategy().findStarts(in: doc) == nil, "\(titles)")
            #expect(ChapterDetector.default.detect(doc).method == .tableOfContents)
        }
        #expect(!OutlineStrategy.isPageLabel("Chapter 3") && !OutlineStrategy.isPageLabel("Freedom"))
        #expect(OutlineStrategy.isPageLabel("p. 12") && OutlineStrategy.isPageLabel("Untitled 2"))
    }

    // MARK: - Ingest

    @Test func ingestKeepsTheOutline() throws {
        let with = LineExtractor().extract(try #require(PDFDocument(url: Fixture.withOutline.url)))
        let outline = try #require(with.outline)
        #expect(outline.map(\.title) == ["Title Page", "Contents", "Introduction", "The Meditations", "Book One",
                                         "Book Two", "Book Three", "Book Four", "Notes", "Index"])
        #expect(outline.map(\.level) == [0, 0, 0, 0, 1, 1, 1, 1, 0, 0])
        #expect(outline.map(\.pageIndex) == [0, 2, 3, 4, 4, 5, 6, 7, 8, 9])
        #expect(outline[1].top != nil && outline[9].top == nil)   // "Index" has no y in the PDF
        #expect(LineExtractor().extract(try #require(PDFDocument(url: Fixture.noOutline.url))).outline == nil)
    }

    @Test func oldDocumentJSONWithoutOutlineStillDecodes() throws {
        let old = #"{"pages":[],"bodyFontSize":11}"#
        let doc = try JSONDecoder().decode(ExtractedDocument.self, from: Data(old.utf8))
        #expect(doc.outline == nil)
        var withOutline = doc
        withOutline.outline = [OutlineEntry(title: "A", level: 0, pageIndex: 3, top: 72)]
        let back = try JSONDecoder().decode(ExtractedDocument.self, from: JSONEncoder().encode(withOutline))
        #expect(back == withOutline)
    }
}
