import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import AudiobookCore

/// Pages are 432 x 648 pt (zones: top edge < 58 pt, bottom > 590 pt by line centre), body 11 pt at pitch 15.
struct FurnitureFilterTests {
    // MARK: - Helpers

    /// A body page: optional header at the top, 8 body lines from y = 100, optional page number at the bottom.
    private func bodyPage(header: String? = nil, number: String? = nil, words: String = "Body line") -> PageBuilder {
        var p = PageBuilder()
        if let header { p.header(header) }
        p.paragraph((1...8).map { "\(words) \($0) of a real sentence." }, top: 100, pitch: 15)
        if let number { p.pageNumber(number) }
        return p
    }

    private struct Run {
        let result: LineFilterResult
        var kept: [String] { result.lines.map(\.text) }
        func reason(_ text: String) -> RemovalReason? { result.removed.first { $0.text == text }?.reason }
    }

    /// Filters the lines of `pages` (all pages by default) of `doc`.
    private func run(_ doc: ExtractedDocument, pages: Range<Int>? = nil, title: String? = nil,
                     layout: BookLayout? = nil) -> Run {
        let range = pages ?? 0..<doc.pages.count
        let lines = range.flatMap { doc.pages[$0].lines }
        let layout = layout ?? LayoutProfiler().profile(doc)
        return Run(result: FurnitureFilter().filter(lines: lines, document: doc, layout: layout, chapterTitle: title))
    }

    private func run(_ pages: [PageBuilder], chapter: Range<Int>? = nil, title: String? = nil) -> Run {
        run(DocumentBuilder.document(layoutPages: pages), pages: chapter, title: title)
    }

    private func mapLines(_ doc: ExtractedDocument, _ change: (inout LineRecord) -> Void) -> ExtractedDocument {
        var doc = doc
        for p in doc.pages.indices {
            for l in doc.pages[p].lines.indices { change(&doc.pages[p].lines[l]) }
        }
        return doc
    }

    // MARK: - Page numbers

    @Test(arguments: ["12", "- 12 -", "— 12 —", "–12–", "[12]", "Page 12", "page 12 of 300",
                      "12 | Meditations", "Meditations | 12", "xii", "XII"])
    func pageNumberInBottomZoneIsDropped(_ text: String) {
        let r = run([bodyPage(number: text)])
        #expect(r.reason(text) == .pageNumber)
        #expect(r.kept.count == 8)
    }

    @Test(arguments: ["12", "- 12 -", "Page 12", "xii", "12 | Meditations"])
    func pageNumberInTopZoneIsDropped(_ text: String) {
        var p = bodyPage()
        p.centered(text, y: 30)
        let r = run([p])
        #expect(r.reason(text) == .pageNumber)
        #expect(r.kept.count == 8)
    }

    @Test func numbersOutsideTheZonesOrNotPageNumbersAreKept() {
        var p = bodyPage()
        p.centered("12", y: 300)              // mid-page: a list number or a table cell
        p.centered("XII", y: 30)              // uppercase Roman in the top zone: a section number, not a folio
        p.centered("12 apples", y: 610)       // not a page-number pattern
        let r = run([p])
        #expect(r.result.removed.isEmpty)
        #expect(r.kept.contains("12") && r.kept.contains("XII") && r.kept.contains("12 apples"))
    }

    @Test func largeNumberIsNotAPageNumber() {
        var p = bodyPage()
        p.centered("3", y: 20, size: 30, bold: true)   // a chapter number drawn big
        #expect(run([p]).kept.contains("3"))
    }

    @Test func pageNumberPatterns() {
        for s in ["7", "1234", "- 7 -", "—7—", "(7)", "Page 7", "p. 7", "Page 7 of 90", "iv", "7 | Book One",
                  "Book One | 7", "xii · The Title"] {
            #expect(FurnitureFilter.isPageNumber(s, allowUpperRoman: false), "\(s)")
        }
        for s in ["12345", "7 apples", "Page", "mild", "iiii", "XII", "7 | 8", "1984 was a year", "- -"] {
            #expect(!FurnitureFilter.isPageNumber(s, allowUpperRoman: false), "\(s)")
        }
        #expect(FurnitureFilter.isPageNumber("XII", allowUpperRoman: true))
    }

    // MARK: - Running-head keys

    @Test func repeatedHeaderAndFooterAreDropped() {
        let pages = (0..<8).map { i -> PageBuilder in
            var p = bodyPage(header: "THE BOOK TITLE", number: "\(i + 1)")
            p.centered("A Publisher Name", y: 590)
            return p
        }
        let r = run(pages)
        #expect(r.result.removed.filter { $0.reason == .runningHeader }.count == 8)
        #expect(r.result.removed.filter { $0.reason == .runningFooter }.count == 8)
        #expect(r.result.removed.filter { $0.reason == .pageNumber }.count == 8)
        #expect(r.reason("THE BOOK TITLE") == .runningHeader)
        #expect(r.reason("A Publisher Name") == .runningFooter)
        #expect(r.kept.count == 64)
    }

    @Test func alternatingHeadersBelowHalfAreDropped() {
        // "MEDITATIONS" on 3 of 10 pages and "MARCUS AURELIUS" on 4 of 10: neither reaches 50%.
        let headers: [String?] = [nil, "MARCUS AURELIUS", "MEDITATIONS", "MARCUS AURELIUS", "MEDITATIONS",
                                  "MARCUS AURELIUS", "MEDITATIONS", "MARCUS AURELIUS", nil, nil]
        let pages = headers.enumerated().map { i, h in bodyPage(header: h, number: "\(i + 1)") }
        let doc = DocumentBuilder.document(layoutPages: pages)
        #expect(LayoutProfiler().profile(doc).runningHeadKeys == ["marcus aurelius", "meditations"])
        let r = run(doc)
        #expect(r.result.removed.filter { $0.text == "MEDITATIONS" && $0.reason == .runningHeader }.count == 3)
        #expect(r.result.removed.filter { $0.text == "MARCUS AURELIUS" && $0.reason == .runningHeader }.count == 4)
        #expect(r.kept.count == 80)
        #expect(!r.kept.contains { $0.hasPrefix("M") })
    }

    @Test func headerWithPageNumberInOneLineIsDropped() {
        let pages = (0..<6).map { i in bodyPage(header: "\(i + 10)   THE BOOK TITLE") }
        let r = run(pages)
        #expect(r.result.removed.count == 6 && r.result.removed.allSatisfy { $0.reason == .runningHeader })
    }

    // MARK: - Running heads that change per page

    @Test func headerEqualToTheChapterTitleIsDropped() {
        // Body-size, right-aligned head: only the title rule can catch it.
        func page(_ head: String) -> PageBuilder {
            var p = bodyPage()
            p.line(head, y: 30, x: 250, width: 110)
            return p
        }
        let pages = [page("THE SECOND BOOK"), page("The Second Book 13")]
        let r = run(pages, title: "Book 2: The Second Book")
        #expect(r.reason("THE SECOND BOOK") == .runningHeader)
        #expect(r.reason("The Second Book 13") == .runningHeader)
        #expect(r.kept.count == 16)
        #expect(run(pages).result.removed.isEmpty)
    }

    @Test func headerEqualToAHeadingElsewhereIsDropped() {
        var opening = PageBuilder()
        opening.heading("A Quiet Place", y: 100)
        opening.paragraph(PageBuilder.filler(6), top: 140)
        var next = bodyPage()
        next.centered("A Quiet Place", y: 30)
        let r = run([opening, next], chapter: 1..<2)
        #expect(r.reason("A Quiet Place") == .runningHeader)
        // Without the heading elsewhere nothing says it is a header: kept.
        #expect(run([bodyPage(), next], chapter: 1..<2).kept.contains("A Quiet Place"))
    }

    @Test func headerOnTheRowOfAPageNumberIsDropped() {
        var p = bodyPage()
        p.line("12", y: 30, x: 72, width: 12)
        p.centered("Varying Head", y: 30)
        let r = run([p])
        #expect(r.reason("12") == .pageNumber)
        #expect(r.reason("Varying Head") == .runningHeader)
        var alone = bodyPage()
        alone.centered("Varying Head", y: 30)
        #expect(run([alone]).kept.contains("Varying Head"))
    }

    @Test func footerOnTheRowOfAPageNumberIsDropped() {
        var p = bodyPage()
        p.line("The Varying Footer", y: 608, x: 72, width: 100)
        p.line("12", y: 608, x: 348, width: 12)
        let r = run([p])
        #expect(r.reason("The Varying Footer") == .runningFooter)
        #expect(r.reason("12") == .pageNumber)
    }

    @Test func smallHeaderFollowedByAGapIsDropped() {
        let r = run([bodyPage(), bodyPage(header: "A Varying Head")], chapter: 0..<2)
        #expect(r.reason("A Varying Head") == .runningHeader)
        #expect(r.kept.count == 16)
    }

    @Test func smallLineCloseToTheBodyIsKept() {
        var p = PageBuilder()
        p.line("small caps opening words", y: 40, size: 9)
        p.paragraph(PageBuilder.filler(6), top: 55)
        let r = run([bodyPage(), p], chapter: 0..<2)
        #expect(r.result.removed.isEmpty)
    }

    @Test func headerInAnotherFontIsDroppedOnlyWhenNotInTheColumn() {
        var p = bodyPage()
        p.centered("Varying Italic Head", y: 30)
        var left = bodyPage()
        left.line("Varying Italic Head", y: 30, x: 72, width: 120)
        func italic(_ pages: [PageBuilder]) -> ExtractedDocument {
            mapLines(DocumentBuilder.document(layoutPages: pages)) {
                $0.fontName = $0.text.hasPrefix("Varying") ? "Times-Italic" : "Times-Roman"
            }
        }
        let doc = italic([bodyPage(), p])
        #expect(run(doc, pages: 0..<2).reason("Varying Italic Head") == .runningHeader)
        // Aligned to the column in another font: could be an italic first line, kept.
        let docLeft = italic([bodyPage(), left])
        #expect(run(docLeft, pages: 0..<2).kept.contains("Varying Italic Head"))
    }

    @Test func linesBelowRealTextAreNeverPeeled() {
        // A body line sits in the top zone above a small line: the small line is not at the page edge.
        var p = PageBuilder()
        p.line("A real first line of text", y: 20)
        p.line("tiny", y: 35, x: 200, width: 20, size: 8)
        p.paragraph(PageBuilder.filler(6), top: 100)
        let r = run([bodyPage(), p], chapter: 1..<2)
        #expect(r.result.removed.isEmpty)
    }

    // MARK: - Must not drop

    @Test func firstLineOfAnOpeningPageInTheTopZoneIsKept() {
        // The chapter starts high on the page in a smaller font (small caps), followed by a gap: the font/gap
        // rule would drop it on any other page.
        var opening = PageBuilder()
        opening.line("THE FIRST WORDS of the chapter", y: 30, size: 9.5)
        opening.paragraph(PageBuilder.filler(6), top: 60)
        opening.pageNumber("7")
        let doc = DocumentBuilder.document(layoutPages: [bodyPage(), opening])
        let r = run(doc, pages: 1..<2)
        #expect(r.kept.first == "THE FIRST WORDS of the chapter")
        #expect(r.reason("7") == .pageNumber)
        // The same line on a later page of the chapter is a header.
        #expect(run(doc, pages: 0..<2).reason("THE FIRST WORDS of the chapter") == .runningHeader)
    }

    @Test func bodyFirstLineEqualToARunningHeadIsKept() {
        // Every page has the "MEDITATIONS" head; the opening page has none and starts with a body line "Meditations."
        var pages = (0..<6).map { bodyPage(header: "MEDITATIONS", number: "\($0 + 1)") }
        var opening = PageBuilder()
        opening.paragraph(["Meditations.", "The rest of the first paragraph goes on here."], top: 30)
        opening.paragraph(PageBuilder.filler(6), top: 70)
        pages.append(opening)
        let r = run(pages, chapter: 6..<7)
        #expect(r.result.removed.isEmpty)
        #expect(r.kept.first == "Meditations.")
    }

    @Test func oneLineLastParagraphNearTheBottomIsKept() {
        var pages = (0..<6).map { bodyPage(header: "MEDITATIONS", number: "\($0 + 1)") }
        var last = PageBuilder()
        last.header("MEDITATIONS")
        last.paragraph((1...6).map { "Long body line \($0) of the paragraph." }, top: 495)   // ends at y = 570
        last.line("Meditations.", y: 585, width: 70)      // centre 591.6: bottom zone; same text as the head key
        last.pageNumber("7", y: 615)
        pages.append(last)
        let r = run(pages, chapter: 6..<7)
        #expect(r.kept.contains("Meditations."))
        #expect(r.reason("7") == .pageNumber)
        #expect(r.reason("MEDITATIONS") == .runningHeader)
    }

    @Test func refrainRepeatedInTheTopZoneIsKept() {
        let pages = (0..<8).map { i -> PageBuilder in
            var p = PageBuilder()
            p.paragraph(["And still the river ran.", "The verse goes on below it, page \(i)."], top: 25)
            p.paragraph(PageBuilder.filler(6), top: 100)
            p.pageNumber("\(i + 1)")
            return p
        }
        let doc = DocumentBuilder.document(layoutPages: pages)
        // The profiler sees it as a running head; the filter must still keep it.
        #expect(LayoutProfiler().profile(doc).runningHeadKeys.contains("and still the river ran"))
        let r = run(doc)
        #expect(r.kept.filter { $0 == "And still the river ran." }.count == 8)
        #expect(r.result.removed.allSatisfy { $0.reason == .pageNumber })
    }

    @Test func headingAtThePageTopListedInTheOutlineIsKept() {
        var p = PageBuilder()
        p.heading("The Dependency Rule", y: 30, size: 16)
        p.paragraph(PageBuilder.filler(6), top: 100)
        var doc = DocumentBuilder.document(layoutPages: [bodyPage(), p])
        doc.outline = [OutlineEntry(title: "The Dependency Rule", level: 1, pageIndex: 1)]
        #expect(run(doc).result.removed.isEmpty)
    }

    @Test func headingSizedRepeatOfTheChapterTitleIsDropped() {
        var p = PageBuilder()
        p.heading("The Harbor", y: 30, size: 16)
        p.paragraph(PageBuilder.filler(6), top: 100)
        let r = run([bodyPage(), p], title: "The Harbor")
        #expect(r.reason("The Harbor") == .runningHeader)
        #expect(r.kept.count == 14)
    }

    @Test func yearClosingAParagraphAtThePageTopIsKept() {
        var p = PageBuilder()
        p.line("1984", y: 30, width: 24)
        p.paragraph(PageBuilder.filler(6), top: 52)
        p.pageNumber("2")
        let r = run([bodyPage(number: "1"), p, bodyPage(number: "3")])
        #expect(r.kept.contains("1984"))
        #expect(r.result.removed.map(\.text) == ["1", "2", "3"])
    }

    @Test(arguments: ["mix", "I"])
    func shortWordClosingAParagraphAtThePageBottomIsKept(_ word: String) {
        var p = PageBuilder()
        p.paragraph((1...6).map { "Long body line \($0) of the paragraph." }, top: 495)   // ends at y = 570
        p.line(word, y: 585, width: 20)
        p.pageNumber("2", y: 615)
        let r = run([bodyPage(number: "1"), p, bodyPage(number: "3")])
        #expect(r.kept.contains(word))
        #expect(r.result.removed.map(\.text) == ["1", "2", "3"])
    }

    @Test func tightAlignedPageNumberInSequenceIsDropped() {
        func page(_ number: String) -> PageBuilder {
            var p = PageBuilder()
            p.paragraph((1...6).map { "Long body line \($0) of the paragraph." }, top: 495)
            p.line(number, y: 585, width: 12)
            return p
        }
        let r = run([page("7"), page("8")])
        #expect(r.result.removed.map(\.text) == ["7", "8"])
        #expect(r.result.removed.allSatisfy { $0.reason == .pageNumber })
        // Alone, or out of step with its neighbour, it could be the paragraph's last word: kept.
        #expect(run([page("7")]).result.removed.isEmpty)
        #expect(run([page("7"), page("12")]).result.removed.isEmpty)
    }

    @Test func smallEpigraphAtThePageTopIsKept() {
        var p = PageBuilder()
        p.line("Love all, trust a few.", y: 25, size: 9)
        p.line("— Shakespeare", y: 40, size: 9)
        p.paragraph(PageBuilder.filler(6), top: 100)
        #expect(run([bodyPage(), p]).result.removed.isEmpty)
    }

    @Test(arguments: ["Love all, trust a few.", "— Shakespeare", "-Shakespeare", "–Shakespeare", "― Shakespeare"])
    func smallSentenceOrAttributionFollowedByAGapIsKept(_ text: String) {
        #expect(run([bodyPage(), bodyPage(header: text)]).result.removed.isEmpty)
    }

    // MARK: - Notes section (Milestone 1.2 follow-up)

    @Test func runningHeaderInsideNotesIsDropped() {
        var pages = (0..<4).map { bodyPage(number: "\($0 + 1)") }
        var first = PageBuilder()
        first.heading("Notes", y: 100)
        first.paragraph((1...8).map { "\($0)  A note about something in the text." }, top: 140, pitch: 11, size: 9)
        first.pageNumber("5")
        pages.append(first)
        for n in 0..<2 {
            var p = PageBuilder()
            p.header("NOTES")
            p.paragraph((1...8).map { "\($0 + 8 * (n + 1))  Another note here." }, top: 100, pitch: 11, size: 9)
            p.pageNumber("\(6 + n)")
            pages.append(p)
        }
        let doc = DocumentBuilder.document(layoutPages: pages)
        let lines = (4..<7).flatMap { doc.pages[$0].lines }.filter { $0.text != "Notes" }  // heading removed
        let layout = LayoutProfiler().profile(doc)
        for title in ["Notes", nil] as [String?] {
            let r = FurnitureFilter().filter(lines: lines, document: doc, layout: layout, chapterTitle: title)
            #expect(r.removed.filter { $0.text == "NOTES" }.map(\.reason) == [.runningHeader, .runningHeader])
            #expect(r.lines.count == 24)
            #expect(r.removed.count == 5)
        }
    }

    // MARK: - Stored heading keys

    private func notesDocument(withHeading: Bool) -> ExtractedDocument {
        var pages = (0..<4).map { bodyPage(number: "\($0 + 1)") }
        var first = PageBuilder()
        if withHeading { first.heading("Notes", y: 100) }
        first.paragraph((1...8).map { "\($0)  A note about something in the text." }, top: 140, pitch: 11, size: 9)
        first.pageNumber("5")
        pages.append(first)
        for n in 0..<2 {
            var p = PageBuilder()
            p.header("NOTES")
            p.paragraph((1...8).map { "\($0 + 8 * (n + 1))  Another note here." }, top: 100, pitch: 11, size: 9)
            p.pageNumber("\(6 + n)")
            pages.append(p)
        }
        return DocumentBuilder.document(layoutPages: pages)
    }

    @Test func storedHeadingKeysGiveTheSameResultAsScanning() {
        let doc = notesDocument(withHeading: true)
        let lines = (4..<7).flatMap { doc.pages[$0].lines }.filter { $0.text != "Notes" }
        let profiled = LayoutProfiler().profile(doc)
        #expect(profiled.headingKeys?.contains("notes") == true)
        #expect(profiled.headingKeys == profiled.headingKeys?.sorted())
        var scanned = profiled
        scanned.headingKeys = nil
        for title in ["Notes", nil] as [String?] {
            let a = FurnitureFilter().filter(lines: lines, document: doc, layout: profiled, chapterTitle: title)
            let b = FurnitureFilter().filter(lines: lines, document: doc, layout: scanned, chapterTitle: title)
            #expect(a.lines == b.lines)
            #expect(a.removed == b.removed)
            #expect(a.removed.contains { $0.text == "NOTES" })
        }
    }

    @Test func outlineTitleCountsEvenWithStoredHeadingKeys() {
        var doc = notesDocument(withHeading: false)
        let layout = LayoutProfiler().profile(doc)
        #expect(layout.headingKeys?.contains("notes") == false)
        let lines = (5..<7).flatMap { doc.pages[$0].lines }
        let without = FurnitureFilter().filter(lines: lines, document: doc, layout: layout)
        // The chapter's first line is exempt from the font/gap rule, so only the outline can drop it.
        #expect(without.removed.filter { $0.text == "NOTES" }.count == 1)
        doc.outline = [OutlineEntry(title: "Notes", level: 0, pageIndex: 4)]
        let with = FurnitureFilter().filter(lines: lines, document: doc, layout: layout)
        #expect(with.removed.filter { $0.text == "NOTES" }.count == 2)
    }

    // MARK: - No positions

    @Test func withoutBoundsOnlyEdgeLinesAreDropped() {
        var pages = (0..<6).map { i -> PageBuilder in
            var p = bodyPage(header: "THE BOOK TITLE", number: "\(i + 1)")
            p.line("12", y: 150, x: 72, width: 12)                 // mid-page number: kept
            p.line("The Book Title", y: 160, x: 72, width: 80)     // mid-page key match: kept
            return p
        }
        pages[5] = bodyPage(header: "THE BOOK TITLE", number: "- 6 -")
        let withBounds = DocumentBuilder.document(layoutPages: pages)
        let layout = LayoutProfiler().profile(withBounds)
        #expect(layout.runningHeadKeys == ["the book title"])
        let doc = mapLines(withBounds) { $0.bounds = nil }
        let r = run(doc, layout: layout)
        #expect(r.result.warnings == [FurnitureFilter.noBoundsWarning])
        #expect(r.result.removed.filter { $0.reason == .runningHeader }.count == 6)
        #expect(r.result.removed.filter { $0.reason == .pageNumber }.count == 6)
        #expect(r.result.removed.count == 12)
        #expect(r.kept.filter { $0 == "12" }.count == 5)
        #expect(r.kept.filter { $0 == "The Book Title" }.count == 5)
    }

    @Test func withoutBoundsOnlyExactPatternsAreDropped() {
        var p = PageBuilder()
        p.line("12 apples were on the table.", y: 30)
        p.paragraph(PageBuilder.filler(4), top: 100)
        p.line("The end of the page", y: 600)
        let doc = mapLines(DocumentBuilder.document(layoutPages: [p])) { $0.bounds = nil }
        let r = run(doc)
        #expect(r.result.removed.isEmpty)
        #expect(r.result.warnings.count == 1)
    }

    @Test func withBoundsThereIsNoWarning() {
        #expect(run([bodyPage(number: "1")]).result.warnings.isEmpty)
    }

    @Test func emptyInputGivesEmptyOutput() {
        let doc = DocumentBuilder.document(layoutPages: [bodyPage()])
        let r = FurnitureFilter().filter(lines: [], document: doc, layout: LayoutProfiler().profile(doc))
        #expect(r.lines.isEmpty && r.removed.isEmpty && r.warnings.isEmpty)
    }

    @Test func positionsAndOrderArePreserved() {
        let doc = DocumentBuilder.document(layoutPages: (0..<5).map { bodyPage(header: "HEAD", number: "\($0 + 1)") })
        let r = run(doc)
        #expect(r.result.lines.map { TextPosition(pageIndex: $0.pageIndex, lineIndex: $0.lineIndex) }
                == r.result.lines.map { TextPosition(pageIndex: $0.pageIndex, lineIndex: $0.lineIndex) }.sorted())
        let first = r.result.removed.first
        #expect(first?.position == TextPosition(pageIndex: 0, lineIndex: 0))
        #expect(first?.text == "HEAD")
    }

    // MARK: - Fixtures end to end

    /// Lines of each detected chapter after its heading lines, with the heading text as title.
    private func chapters(_ doc: ExtractedDocument) -> [(title: String, kind: ChapterKind, lines: [LineRecord])] {
        ChapterDetector.default.detect(doc).chapters.map { c in
            var all: [LineRecord] = []
            for p in c.start.pageIndex...min(c.end.pageIndex, doc.pages.count - 1) {
                for line in doc.pages[p].lines {
                    let pos = TextPosition(pageIndex: p, lineIndex: line.lineIndex)
                    if pos >= c.start && pos < c.end { all.append(line) }
                }
            }
            let title = all.prefix(c.headingLines).map(\.text).joined(separator: " ")
            return (title, c.kind, Array(all.dropFirst(c.headingLines)))
        }
    }

    @Test func withOutlineFixtureLosesOnlyFurniture() throws {
        let pdf = try #require(PDFDocument(url: Fixture.withOutline.url))
        let doc = LineExtractor().extract(pdf)
        let layout = LayoutProfiler().profile(doc)
        var kept: [String] = [], removed: [RemovedLine] = []
        for c in chapters(doc) {
            let r = FurnitureFilter().filter(lines: c.lines, document: doc, layout: layout,
                                             chapterTitle: c.title.isEmpty ? nil : c.title)
            kept += r.lines.map(\.text); removed += r.removed
            #expect(r.warnings.isEmpty)
        }
        #expect(!kept.contains { $0.contains("MEDITATIONS") || $0.contains("George Long, translator") })
        #expect(!kept.contains { FurnitureFilter.isPageNumber($0, allowUpperRoman: true) })
        // Only headers and page numbers went: a header on pages 4-10 (indexes 3-9), a number on pages 3-10.
        // Each header sits above the next chapter's heading, so it belongs to the previous chapter's range.
        #expect(removed.allSatisfy { r in
            r.reason == .pageNumber ? FurnitureFilter.isPageNumber(r.text, allowUpperRoman: false)
                : r.reason == .runningHeader && (r.text == "MEDITATIONS" || r.text.hasSuffix("George Long, translator"))
        })
        #expect(removed.filter { $0.reason == .runningHeader }.count == 7)
        #expect(removed.filter { $0.reason == .pageNumber }.count == 8)
        // Body text and footnotes are intact.
        #expect(kept.contains { $0.hasPrefix("From my grandfather Verus") })
        #expect(kept.contains { $0.hasPrefix("1 Epictetus, the Stoic philosopher") })
        #expect(kept.contains { $0.contains("his own soul.") })
        #expect(kept.contains { $0.hasPrefix("3") && $0.contains("favourite figure") })   // Notes
    }

    @Test func tocOffsetFixtureDropsVaryingChapterHeads() throws {
        let pdf = try #require(PDFDocument(url: Fixture.tocOffset.url))
        let doc = LineExtractor().extract(pdf)
        let layout = LayoutProfiler().profile(doc)
        let heads: Set<String> = ["Introduction", "What I Owe to Others", "The Morning Resolve",
                                  "On the Shortness of Life", "The Ruling Faculty", "Of the Common Nature",
                                  "The Inner Citadel of the Mind", "Notes", "Index"]
        var kept: [String] = [], removed: [RemovedLine] = []
        var topZoneLines = 0
        for c in chapters(doc) where c.kind == .body || c.title == "Notes" {
            let r = FurnitureFilter().filter(lines: c.lines, document: doc, layout: layout,
                                             chapterTitle: c.title.isEmpty ? nil : c.title)
            kept += r.lines.map(\.text); removed += r.removed
            topZoneLines += c.lines.filter { Double($0.bounds!.midY) < 0.09 * doc.pages[$0.pageIndex].height }.count
        }
        // Every top-zone line of these chapters is a running head, and all of them went.
        #expect(topZoneLines > 5)
        #expect(removed.filter { $0.reason == .runningHeader }.count == topZoneLines)
        #expect(!kept.contains { heads.contains($0) })
        #expect(!kept.contains { FurnitureFilter.isPageNumber($0, allowUpperRoman: true) })
        #expect(removed.allSatisfy { r in
            r.reason == .pageNumber ? FurnitureFilter.isPageNumber(r.text, allowUpperRoman: false)
                : r.reason == .runningHeader && heads.contains(r.text)
        })
    }
}
