import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

@Suite struct TitleMatcherTests {
    // MARK: Helpers

    /// `count` lines of ordinary body text.
    private func body(_ count: Int) -> [Line] {
        (0..<count).map { Line("Plain body text number \($0) goes on for a while, as body text in a book does.") }
    }

    private func heading(_ text: String, size: Double = 18) -> Line { Line(text).heading(size: size).bold }

    /// A running header at the top of the page; the first content line must then get its own `.at(y: 72)`.
    private func header(_ text: String) -> Line { Line(text).heading(size: 9).at(y: 30) }

    private func entry(_ title: String, _ page: Int?, label: String? = nil) -> TOCEntry {
        TOCEntry(title: title, printedPage: page, printedLabel: label ?? page.map(String.init))
    }

    /// Pages of body text, with `overrides` replacing whole pages by index.
    private func book(pages count: Int, _ overrides: [Int: [Line]]) -> ExtractedDocument {
        DocumentBuilder.document(pages: (0..<count).map { overrides[$0] ?? body(20) })
    }

    private func run(_ entries: [TOCEntry], _ doc: ExtractedDocument, toc: [Int] = [1]) -> TitleMatcher.Result {
        TitleMatcher().match(entries: entries, in: doc, tocPages: toc)
    }

    private func pos(_ page: Int, _ line: Int) -> TextPosition { TextPosition(pageIndex: page, lineIndex: line) }

    // MARK: Tests

    @Test func learnsOffsetOf14() {
        let doc = book(pages: 26, [15: [heading("Beginnings")] + body(15),
                                   18: [heading("The Middle Years")] + body(15),
                                   21: [heading("Endings")] + body(15)])
        let r = run([entry("Chapter 1: Beginnings", 1), entry("Chapter 2: The Middle Years", 4),
                     entry("Chapter 3: Endings", 7)], doc, toc: [2])
        #expect(r.pageOffset == 14)
        #expect(r.starts.map(\.position) == [pos(15, 0), pos(18, 0), pos(21, 0)])
        #expect(r.starts.allSatisfy { $0.match == .exact && $0.headingLines == 1 })
        #expect(r.starts.map(\.title) == ["Chapter 1: Beginnings", "Chapter 2: The Middle Years", "Chapter 3: Endings"])
        #expect(r.starts.map(\.tocLabel) == ["1", "4", "7"])
        #expect(r.warnings.isEmpty)
    }

    @Test func chapterStartingMidPage() {
        let doc = book(pages: 8, [3: [heading("First")] + body(10),
                                  4: body(12) + [heading("Second")] + body(5)])
        let r = run([entry("First", 1), entry("Second", 2)], doc)
        #expect(r.starts.map(\.position) == [pos(3, 0), pos(4, 12)])
        #expect(r.pageOffset == 2)
    }

    @Test func titleMentionedInASentenceBeforeTheHeading() {
        let doc = book(pages: 8, [
            2: [heading("Preface")] + body(3) + ["We will come back to the Morning Resolve in a later chapter of this book."],
            3: ["As the Morning Resolve shows, every day begins with a choice that is easy to forget."] + body(6)
                + [heading("The Morning Resolve")] + body(5),
        ])
        let r = run([entry("Preface", 1), entry("Chapter 2: The Morning Resolve", 2)], doc)
        #expect(r.starts.map(\.position) == [pos(2, 0), pos(3, 7)])
        #expect(r.starts[1].match == .exact)
    }

    @Test(arguments: ["The Call We Fear", "THE CALL WE FEAR"])
    func runningHeaderEqualToTheTitleIsNotTheHeading(headerText: String) {
        // Pages 3-6 carry the chapter title as a running header; the heading is on page 4.
        // Page 3's header comes first in a forward search but must be rejected (all caps included).
        var pages: [Int: [Line]] = [:]
        for p in 3...6 { pages[p] = [header(headerText), Line("Text on a page.").at(y: 72)] + body(10) }
        pages[4] = [header(headerText), heading("The Call We Fear").at(y: 72)] + body(10)
        let r = run([entry("The Call We Fear", 1)], book(pages: 8, pages))
        #expect(r.starts.map(\.position) == [pos(4, 1)])
        #expect(r.starts.first?.match == .exact)
    }

    /// A book with a small top margin and no running headers: every page starts at `y`.
    private func smallMarginBook(y: Double, bold: Bool) -> ExtractedDocument {
        func styled(_ line: Line) -> Line { bold ? line.bold : line }
        let opening: [Line] = ["Body text at the very top of a page, as in books with small margins."]
        var pages = (0..<10).map { _ in [opening[0].at(y: y)] + body(15) }
        pages[3] = [styled(Line("CHAPTER ONE")).at(y: y), styled(Line("Beginnings"))] + body(15)
        pages[5] = [styled(Line("The Middle Years")).at(y: y)] + body(15)
        pages[7] = [styled(Line("Endings").heading(size: 12)).at(y: y)] + body(15)
        return DocumentBuilder.document(pages: pages)
    }

    @Test(arguments: [(60.0, true), (40.0, true), (60.0, false), (40.0, false)])
    func headingsAtTheTopOfPagesWithSmallMargins(y: Double, bold: Bool) {
        let r = run([entry("Chapter One: Beginnings", 1), entry("The Middle Years", 3), entry("Endings", 5)],
                    smallMarginBook(y: y, bold: bold))
        #expect(r.starts.map(\.position) == [pos(3, 0), pos(5, 0), pos(7, 0)])
        #expect(r.starts.map(\.headingLines) == [2, 1, 1])
        #expect(r.starts.allSatisfy { $0.match == .exact })
        #expect(r.pageOffset == 2)
    }

    @Test func fuzzyMatchKeepsDigits() {
        let doc = book(pages: 6, [3: [heading("Chapter Title 10")] + body(5)])
        #expect(run([entry("Chapter Title 1", nil)], doc).starts.isEmpty)
        #expect(run([entry("Chapter Title 10", nil)], doc).starts.map(\.position) == [pos(3, 0)])
    }

    @Test func singleWordTitleWithLigatureLossIsFound() {
        // "fl" lost: "Reflections" comes out as "Re ections"; the page prefilter must not hide it.
        let doc = book(pages: 6, [3: [heading("Re ections")] + body(5)])
        let r = run([entry("Reflections", 1)], doc)
        #expect(r.starts.map(\.position) == [pos(3, 0)])
        #expect(r.starts.first?.match == .fuzzy)
    }

    @Test func missingChapterHeadingIsNotFoundInTheNotes() {
        // Charlie's heading is an image (no text); the Notes repeat every chapter title as a bold subheading.
        var pages: [Int: [Line]] = [3: [heading("Alpha")] + body(5), 5: [heading("Bravo")] + body(5),
                                    9: [heading("Delta")] + body(5), 11: [heading("Echo")] + body(5)]
        pages[30] = [heading("Notes")] + ["Alpha", "Bravo", "Charlie", "Delta", "Echo"]
            .flatMap { [Line($0).bold] + body(3) }
        let r = run([entry("Alpha", 1), entry("Bravo", 3), entry("Charlie", 5), entry("Delta", 7),
                     entry("Echo", 9), entry("Notes", 28)], book(pages: 34, pages))
        #expect(r.starts.map(\.position) == [pos(3, 0), pos(5, 0), pos(7, 0), pos(9, 0), pos(11, 0), pos(30, 0)])
        #expect(r.starts.map(\.match) == [.exact, .exact, .estimated, .exact, .exact, .exact])
        #expect(r.pageOffset == 2)
    }

    @Test func plainBodyLineEqualToTheTitleIsNotAHeading() {
        // A paragraph's last line "freedom." equals the title but has no heading sign.
        let doc = book(pages: 6, [2: body(7) + ["freedom."] + body(3), 4: [heading("Freedom")] + body(5)])
        let r = run([entry("Freedom", nil)], doc)
        #expect(r.starts.map(\.position) == [pos(4, 0)])
    }

    @Test func containedTitleOnlyAcceptedNearTheExpectedPage() {
        // Forward search (no page): a subheading containing the title is skipped for the real heading.
        let early = book(pages: 6, [2: body(3) + [heading("The Roots of Courage", size: 14)] + body(5),
                                    4: [heading("Courage")] + body(5)])
        #expect(run([entry("Courage", nil)], early).starts.map(\.position) == [pos(4, 0)])
        // Near its expected page, a heading that contains the title is accepted (fuzzy).
        let near = book(pages: 8, [3: [heading("Alpha")] + body(5),
                                   5: [heading("The Roots of Courage", size: 14)] + body(5)])
        let r = run([entry("Alpha", 1), entry("Courage", 3)], near)
        #expect(r.starts.map(\.position) == [pos(3, 0), pos(5, 0)])
        #expect(r.starts.map(\.match) == [.exact, .fuzzy])
    }

    @Test func entryWhoseExpectedPageIsBehindTheCursorIsSkippedWithReason() {
        let doc = book(pages: 10, [3: [heading("Alpha")] + body(5), 7: [heading("Bravo")] + body(5)])
        let r = run([entry("Alpha", 1), entry("Bravo", 5), entry("Lost Chapter", 2)], doc)
        #expect(r.starts.map(\.title) == ["Alpha", "Bravo"])
        #expect(r.warnings == ["“Lost Chapter” was not found in the text and its expected page 5 lies before "
                               + "the previous chapter's start; skipped."])
    }

    @Test func headerAndHeadingWithTheSameTextOnOnePage() {
        let doc = book(pages: 6, [2: [header("Notes"), heading("Notes", size: 24).at(y: 72)] + body(5),
                                  3: [header("Notes"), Line("More notes.").at(y: 72)] + body(5)])
        let r = run([entry("Notes", 1)], doc)
        #expect(r.starts.map(\.position) == [pos(2, 1)])
    }

    @Test func splitHeadingStartsAtTheLabelLine() {
        let doc = book(pages: 6, [2: [header("On the Shortness of Life"), heading("CHAPTER 3", size: 24).at(y: 72),
                                      heading("On the Shortness of Life", size: 16)] + body(8)])
        for title in ["Chapter 3: On the Shortness of Life", "On the Shortness of Life", "Chapter 3"] {
            let r = run([entry(title, 4)], doc)
            #expect(r.starts.map(\.position) == [pos(2, 1)], "\(title)")
            #expect(r.starts.first?.headingLines == 2, "\(title)")
            #expect(r.starts.first?.match == .exact, "\(title)")
        }
    }

    @Test func wrongEditionPageNumbersStillMatchTitles() {
        // Printed 1, 10, 20, 30, but the headings sit at offsets 3, 5, 2 and 10.
        let doc = book(pages: 45, [4: [heading("Alpha")] + body(5), 15: [heading("Bravo")] + body(5),
                                   22: [heading("Charlie")] + body(5), 40: [heading("Delta")] + body(5)])
        let r = run([entry("Alpha", 1), entry("Bravo", 10), entry("Charlie", 20), entry("Delta", 30)], doc)
        #expect(r.starts.map(\.position) == [pos(4, 0), pos(15, 0), pos(22, 0), pos(40, 0)])
        #expect(r.starts.allSatisfy { $0.match == .exact })
    }

    @Test func earlyWrongMatchIsOutvoted() {
        var learner = OffsetLearner()
        learner.vote(9)
        #expect(learner.current == 9)
        learner.vote(5)
        #expect(learner.current == 5)  // tie goes to the most recent
        learner.vote(5)
        learner.vote(7)  // one stray later vote does not beat the majority
        #expect(learner.current == 5)
    }

    @Test func missingEntryIsEstimatedOrSkipped() {
        var pages: [Int: [Line]] = [3: [heading("Alpha")] + body(5), 5: [heading("Bravo")] + body(5)]
        pages[7] = [header("Some Book"), Line("First line of page seven.").at(y: 72)] + body(5)
        pages[8] = [header("Some Book"), Line("First line of page eight.").at(y: 72)] + body(5)
        pages[9] = [heading("Delta")] + body(5)
        let r = run([entry("Alpha", 1), entry("Bravo", 3), entry("Ghost Chapter", 5),
                     entry("Phantom Interlude", nil), entry("Delta", 7)], book(pages: 12, pages))
        #expect(r.starts.map(\.title) == ["Alpha", "Bravo", "Ghost Chapter", "Delta"])
        #expect(r.starts.map(\.position) == [pos(3, 0), pos(5, 0), pos(7, 1), pos(9, 0)])
        #expect(r.starts[2].match == .estimated && r.starts[2].headingLines == 0)
        #expect(r.warnings.count == 2)
        #expect(r.warnings.contains { $0.contains("Ghost Chapter") && $0.contains("estimated") })
        #expect(r.warnings.contains { $0.contains("Phantom Interlude") && $0.contains("skipped") })
    }

    @Test func missingEntryWithoutOffsetIsSkipped() {
        let r = run([entry("Nowhere To Be Found", 3)], book(pages: 6, [:]))
        #expect(r.starts.isEmpty && r.pageOffset == nil)
        #expect(r.warnings.count == 1)
    }

    @Test func entriesWithoutPrintedPagesAreSearchedForward() {
        let doc = book(pages: 12, [2: [heading("Prologue")] + body(5), 4: [heading("PART ONE", size: 22)] + body(2),
                                   5: [heading("Arrival")] + body(5), 8: body(4) + [heading("Departure")] + body(5)])
        let r = run([entry("Prologue", nil, label: "ix"), entry("Part One", nil), entry("Arrival", 1),
                     entry("Departure", nil)], doc)
        #expect(r.starts.map(\.position) == [pos(2, 0), pos(4, 0), pos(5, 0), pos(8, 4)])
        #expect(r.starts.map(\.tocLabel) == ["ix", nil, "1", nil])
        #expect(r.pageOffset == 4)
    }

    @Test func ligatureLossMatchesFuzzily() {
        // "Th" lost to a ligature: the heading comes out as "e Call We Fear".
        let doc = book(pages: 6, [3: [heading("e Call We Fear")] + body(5)])
        let r = run([entry("The Call We Fear", 1)], doc)
        #expect(r.starts.map(\.position) == [pos(3, 0)])
        #expect(r.starts.first?.match == .fuzzy)
    }

    @Test func bodyLinesMentioningTheTitleAreNotHeadings() {
        // A short line "see Chapter 2: Resolve" and a sentence are mentions; the real heading follows.
        let doc = book(pages: 6, [2: ["see Chapter 2: Resolve",
                                      "as we will see in the chapter called Resolve, which follows this one closely."]
                                      + body(3) + [heading("Resolve")] + body(3)])
        let r = run([entry("Chapter 2: Resolve", 1)], doc)
        #expect(r.starts.map(\.position) == [pos(2, 5)])
    }

    @Test func tocOffsetFixtureMatchesExpected() throws {
        let doc = LineExtractor().extract(try #require(PDFDocument(url: Fixture.tocOffset.url)))
        let tocPages = try #require(TOCLocator().locate(in: doc))
        let entries = TOCParser.parse(document: doc, tocPages: tocPages)
        let r = TitleMatcher().match(entries: entries, in: doc, tocPages: tocPages)

        let url = try #require(Fixture.tocOffset.expectedJSONURL)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let sections = try #require(root["sections"] as? [[String: Any]]).filter { $0["title"] as? String != "Front matter" }
        let expected = sections.map { s -> (String, TextPosition, Int) in
            let st = s["start"] as! [String: Int]
            return (s["title"] as! String, TextPosition(pageIndex: st["pageIndex"]!, lineIndex: st["lineIndex"]!),
                    s["headingLines"] as! Int)
        }
        #expect(r.starts.map(\.title) == expected.map(\.0))
        #expect(r.starts.map(\.position) == expected.map(\.1))
        #expect(r.starts.map(\.headingLines) == expected.map(\.2))
        #expect(r.starts.allSatisfy { $0.match == .exact })
        #expect(r.pageOffset == 5)
        #expect(r.warnings.isEmpty)
    }

    @Test func partHeadingFollowedByItsChapterOnTheSamePage() {
        let doc = book(pages: 6, [2: [heading("Part One"), heading("Alpha")] + body(10),
                                  4: [heading("Bravo")] + body(10)])
        let r = run([entry("Part One", 2), entry("Alpha", 2), entry("Bravo", 4)], doc, toc: [0])
        #expect(r.starts.map(\.position) == [pos(2, 0), pos(2, 1), pos(4, 0)])
        #expect(r.starts.map(\.headingLines) == [1, 1, 1])
        #expect(r.starts.allSatisfy { $0.match == .exact })
        #expect(r.entryIndices == [0, 1, 2])
    }

    @Test func entryWithoutPageDoesNotStealALaterHeading() {
        // Contents: Alpha 1, Notes (no page), Bravo 2, Notes 3. The back-matter Notes is on page 7.
        let doc = book(pages: 9, [1: [heading("Alpha")] + body(10), 2: [heading("Bravo")] + body(10),
                                  7: [heading("Notes")] + body(10)])
        let r = run([entry("Alpha", 1), entry("Notes", nil), entry("Bravo", 2), entry("Notes", 7)], doc, toc: [0])
        #expect(r.starts.map(\.title) == ["Alpha", "Bravo", "Notes"])
        #expect(r.starts.map(\.position) == [pos(1, 0), pos(2, 0), pos(7, 0)])
        #expect(r.entryIndices == [0, 2, 3])
        #expect(r.warnings.contains { $0.contains("Notes") && $0.contains("skipped") })
    }

    @Test func entryWithoutPageBeforeTheOffsetIsKnown() {
        let doc = book(pages: 9, [2: [heading("Alpha")] + body(10), 7: [heading("Notes")] + body(10)])
        let r = run([entry("Notes", nil), entry("Alpha", 1)], doc, toc: [0])
        #expect(r.starts.map(\.title) == ["Alpha"])
        #expect(r.entryIndices == [1])
    }
}
