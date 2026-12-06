import Testing
import Foundation
@testable import AudiobookCore

/// Printed contents without page numbers (task 13): locating them, parsing them, and matching their
/// titles. Synthetic documents reproduce the layouts of the real test books; no real text is used.
@Suite struct NumberlessContentsTests {
    private static let filler = Line(String(repeating: "lorem ipsum dolor sit amet ", count: 3))
    private func body(_ n: Int = 8) -> [Line] { Array(repeating: Self.filler, count: n) }
    private func prose(_ n: Int = 8) -> [Line] {
        (0..<n).map { Line("This is an ordinary sentence of body text number \($0) without any numbers at the end of it.") }
    }
    private func heading(_ t: String, size: Double = 21) -> Line { Line(t).heading(size: size).bold }
    private func pos(_ p: Int, _ l: Int) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }

    private let titles = ["The Four Ways", "Introduction", "The Road", "A Useful Thing", "We Answer It with Reason",
                          "This Is the Hurdle", "There Is Always Room", "What Comes Next?", "Up!"]

    // MARK: Locator

    @Test func contentsHeadingWithTitleOnlyListOverTwoPages() {
        let page1 = [heading("CONTENTS", size: 17)] + titles.map { Line($0) }
        let page2: [Line] = ["Speak Plainly", "Choose Well", "Keep at It", "Afterword", "Acknowledgments"]
        let doc = DocumentBuilder.document(pages: [["Title"], prose(), page1, page2, prose(), prose()])
        #expect(TOCLocator().locate(in: doc) == [2, 3])
    }

    /// A page of short lines after the contents (an epigraph poem) set at another indent or weight is not
    /// a continuation of the contents.
    @Test func continuationStopsWhenTheListStyleChanges() {
        let page1 = [heading("CONTENTS", size: 17)] + titles.map { Line($0) }
        let poem: [Line] = ["Beyond the hills and far away", "The river runs to meet the sea",
                            "And every stone along the way", "Remembers what it used to be"].map { Line($0).indented(by: 40) }
        let boldList: [Line] = ["Speak Plainly", "Choose Well", "Keep at It", "Afterword"].map { Line($0).bold }
        for next in [poem, boldList] {
            let doc = DocumentBuilder.document(pages: [["Title"], page1, next, prose()])
            #expect(TOCLocator().locate(in: doc) == [1])
        }
    }

    @Test func contentsHeadingFollowedByProseIsNotContents() {
        let doc = DocumentBuilder.document(pages: [["Title"], [heading("Contents", size: 17)] + prose(), prose()])
        #expect(TOCLocator().locate(in: doc) == nil)
    }

    @Test func headinglessNumberedTitleRun() {
        let pages: [[Line]] = [
            ["Title"], ["For my family."],
            [Line("Introduction: A Show").bold, Line("1. Alpha").bold, Line("2. Bravo").bold, Line("3. Charlie").bold],
            ["4. Delta", "5. Echo", "6. Foxtrot", "7. Golf"].map { Line($0).bold },
            ["8. Hotel", "Postscript", "Endnotes", "Acknowledgements"].map { Line($0).bold },
            prose(), prose(),
        ]
        #expect(TOCLocator().locate(in: DocumentBuilder.document(pages: pages)) == [2, 3, 4])

        // A short run, or a numbered list among prose, is not contents.
        let short: [[Line]] = [["Title"], ["1. Alpha", "2. Bravo", "3. Charlie"], prose()]
        #expect(TOCLocator().locate(in: DocumentBuilder.document(pages: short)) == nil)
        let inProse: [[Line]] = [["Title"], prose(4) + ["1. Alpha", "2. Bravo", "3. Charlie", "4. Delta", "5. Echo"] + prose(4)]
        #expect(TOCLocator().locate(in: DocumentBuilder.document(pages: inProse)) == nil)
    }

    // MARK: Parser

    @Test func wrappedTitleJoinsByLineSpacing() {
        // Entries 60 pt apart; the wrapped second line of a long title only 17 pt below it.
        // The leading numbers run 1, 2, 3: chapter numbers, stripped, no pages anywhere.
        let lines: [Line] = [Line("1. Alpha").bold.at(y: 100), Line("2. Bravo").bold.at(y: 160),
                             Line("3. Charlie").bold.at(y: 220),
                             Line("Postscript: A Short Account of How the Town Came to Look the Way").bold.at(y: 280),
                             Line("It Does").bold.at(y: 297), Line("Endnotes").bold.at(y: 357),
                             Line("Acknowledgements").bold.at(y: 417)]
        let entries = TOCParser.parse(pages: DocumentBuilder.document(pages: [lines]).pages)
        #expect(entries.map(\.title) == ["Alpha", "Bravo", "Charlie",
                                         "Postscript: A Short Account of How the Town Came to Look the Way It Does",
                                         "Endnotes", "Acknowledgements"])
        #expect(entries.allSatisfy { $0.printedPage == nil })
        // Evenly spaced lines stay separate entries.
        let even = TOCParser.parse(pages: DocumentBuilder.document(pages: [titles.map { Line($0) }]).pages)
        #expect(even.map(\.title) == titles)
    }

    @Test func centeredPartLinesAreTopLevel() {
        let lines: [Line] = ["Introduction", Line("Part I: DOUBT").heading(size: 15).bold.indented(by: 190),
                             "The Road", "This Is the Hurdle", Line("Part II: RESOLVE").heading(size: 15).bold.indented(by: 170),
                             "Up!", "Choose Well", "Afterword"]
        let entries = TOCParser.parse(pages: DocumentBuilder.document(pages: [lines]).pages)
        #expect(entries.map(\.level) == [1, 0, 1, 1, 0, 1, 1, 1])
        #expect(TOCStrategy.keptRanks(entries) == [0, 1])
    }

    // MARK: Matcher

    /// A heading missing from the text (drawn as an image) whose title comes back later as a heading in
    /// the notes must not be matched there: the search stops at the next entry's heading.
    @Test func missingHeadingIsNotTakenFromTheNotes() {
        let pages: [[Line]] = [
            [heading("Contents", size: 17), "Alpha", "Bravo", "Charlie", "Delta", "Notes"],
            [heading("Alpha")] + body(), body(),    // 1, 2: Bravo's heading is an image, so absent
            [heading("Charlie")] + body(),          // 3
            [heading("Delta")] + body(),            // 4
            [heading("Notes")] + body(3) + [heading("Bravo", size: 14)] + body(3),   // 5
        ]
        let doc = DocumentBuilder.document(pages: pages)
        let entries = ["Alpha", "Bravo", "Charlie", "Delta", "Notes"].map { TOCEntry(title: $0) }
        let r = TitleMatcher().match(entries: entries, in: doc, tocPages: [0])
        #expect(r.starts.map(\.title) == ["Alpha", "Charlie", "Delta", "Notes"])
        #expect(r.starts.map(\.position) == [pos(1, 0), pos(3, 0), pos(4, 0), pos(5, 0)])
        #expect(r.warnings.contains { $0.contains("Bravo") })
    }

    // MARK: End to end

    /// No bookmarks: a "CONTENTS" page with centered part lines and no page numbers, part pages with
    /// their own introduction, and a heading whose "Th" ligature came out as U+0000.
    @Test func titleOnlyContentsWithPartsGivesChapters() {
        let contents: [Line] = [heading("CONTENTS", size: 17), "The Four Ways", "Introduction",
                                Line("Part I: DOUBT").heading(size: 15).bold.indented(by: 190),
                                "The Road We Fear", "We Answer It with Reason", "What Comes Next?",
                                Line("Part II: RESOLVE").heading(size: 15).bold.indented(by: 170),
                                "Up!", "Choose Well", "Afterword", "Acknowledgments"]
        let pages: [[Line]] = [
            ["A Book"], contents,
            [heading("The Four Ways")] + body(), [heading("Introduction")] + body(),
            [heading("PART I", size: 17), heading("DOUBT", size: 30)] + body(),
            [heading("\u{0}e Road We Fear")] + body(), body(),
            [heading("We Answer It with Reason")] + body(), [heading("What Comes Next?")] + body(),
            [heading("PART II", size: 17), heading("RESOLVE", size: 30)] + body(),
            [heading("Up!")] + body(), [heading("Choose Well")] + body(),
            [heading("Afterword")] + body(), [heading("Acknowledgments")] + body(3),
        ]
        let doc = DocumentBuilder.document(pages: pages)
        let result = ChapterDetector.default.detect(doc)
        #expect(result.method == .tableOfContents)
        #expect(result.tocPages == [1])
        #expect(result.chapters.map(\.title) == ["Front matter", "The Four Ways", "Introduction", "Part I: DOUBT",
                                                 "The Road We Fear", "We Answer It with Reason", "What Comes Next?",
                                                 "Part II: RESOLVE", "Up!", "Choose Well", "Afterword", "Acknowledgments"])
        #expect(result.chapters[3].start == pos(4, 0) && result.chapters[3].headingLines == 2)
        #expect(result.chapters[4].start == pos(5, 0) && result.chapters[4].match == .fuzzy)
        #expect(result.chapters.last?.kind == .back)
    }
}
