import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

@Suite struct TOCLocatorTests {
    private let locator = TOCLocator()

    private func prose(_ n: Int = 8) -> [Line] {
        (0..<n).map { Line("This is an ordinary sentence of body text number \($0) without any numbers at the end of it.") }
    }

    private let entries: [Line] = [
        "Introduction ........ 1", "Chapter 1: Beginnings ........ 7", "Chapter 2: The Road ........ 19",
        "Chapter 3: Arrival ........ 33", "Epilogue ........ 51",
    ]

    @Test func headingPresent() {
        let doc = DocumentBuilder.document(pages: [
            ["Title"], prose(),
            [Line("Contents").heading(size: 20).bold] + entries,
            prose(), prose(),
        ])
        #expect(locator.locate(in: doc) == [2])
    }

    @Test func tableOfContentsHeadingWithPunctuation() {
        let doc = DocumentBuilder.document(pages: [["Title"], [Line("— TABLE OF CONTENTS —").heading(size: 18)] + entries, prose()])
        #expect(locator.locate(in: doc) == [1])
    }

    @Test func numberedListWithoutHeading() {
        let doc = DocumentBuilder.document(pages: [["Title"], prose(), entries, prose()])
        #expect(locator.locate(in: doc) == [2])
    }

    @Test func twoPageContents() {
        let doc = DocumentBuilder.document(pages: [
            ["Title"],
            [Line("Contents").heading(size: 20)] + entries,
            [Line("Contents (continued)").heading(size: 20)] + entries,
            prose(),
        ])
        #expect(locator.locate(in: doc) == [1, 2])
    }

    @Test func noContents() {
        let doc = DocumentBuilder.document(pages: [["Title"], prose(), prose(), prose()])
        #expect(locator.locate(in: doc) == nil)
        #expect(locator.locate(in: DocumentBuilder.document(pages: [])) == nil)
    }

    @Test func numberedListFarFromStartIsIgnored() {
        var pages: [[Line]] = Array(repeating: prose(), count: 40)
        pages[30] = [Line("Contents").heading(size: 20)] + entries
        pages[35] = entries
        let doc = DocumentBuilder.document(pages: pages)
        #expect(locator.locate(in: doc) == nil)
    }

    @Test func scanWindowGrowsWithBookLength() {
        var pages: [[Line]] = Array(repeating: prose(), count: 300)
        pages[25] = [Line("Contents").heading(size: 20)] + entries
        #expect(locator.locate(in: DocumentBuilder.document(pages: pages)) == [25])
    }

    @Test func romanFootersDoNotTrigger() {
        let page: [Line] = prose(3) + ["iv"]
        let doc = DocumentBuilder.document(pages: [page, page, ["Preface", "xii", "A few words here and there.", "7"]])
        #expect(locator.locate(in: doc) == nil)
    }

    @Test func onePageNumberedOfTwoLinesIsNotEnough() {
        let doc = DocumentBuilder.document(pages: [["Dedication to my family", "Page notes ..... 3"], prose()])
        #expect(locator.locate(in: doc) == nil)
    }

    @Test func chapterLabelsAloneAreNotPageNumbers() {
        let doc = DocumentBuilder.document(pages: [["Chapter 1", "Chapter 2", "Chapter 3", "Chapter 4"], prose()])
        #expect(locator.locate(in: doc) == nil)
    }

    @Test func realFixture() throws {
        let pdf = try #require(PDFDocument(url: Fixture.tocOffset.url))
        let doc = LineExtractor().extract(pdf)
        #expect(locator.locate(in: doc) == [3, 4])
    }

    @Test func contentsContinuingPastScanWindowAreAllReturned() {
        // 100 pages: scan window is 20; contents start on page 18 and run to page 24.
        var pages: [[Line]] = Array(repeating: prose(), count: 100)
        pages[18] = [Line("Contents").heading(size: 20)] + entries
        for p in 19...24 { pages[p] = entries }
        #expect(locator.locate(in: DocumentBuilder.document(pages: pages)) == Array(18...24))
    }

    @Test func preCheckAgreesWithRegexes() {
        let lines = [
            "Introduction ........ 1", "Chapter 1: Beginnings ........ 7", "Preface\txii", "Preface . . . iv",
            "Preface   xii", "Preface  12   ", "Preface 12", "A Study in Scarlet 123", "Chapter 3", "Chapter 3  ",
            "12", "1234", "12345", "xii", "", "   ", "Hello world", "Words ending in d", "Words ending in m",
            "Wisdom", "Madam  mid", "Gold\u{2026}\u{2026} 17", "Part_1", "a.....12", "x . 5", "Title\t",
            "Title ....", "Title \u{0661}\u{0662}", "1. Intro   9\n", "Zed  MCMXC", "Index ... MMMMMMMMM",
        ]
        for line in lines {
            let regex = TOCLocator.endsWithPageNumberByRegex(line)
            if regex { #expect(TOCLocator.canEndWithPageNumber(line), "rejected \(line.debugDescription)") }
            #expect(TOCLocator.endsWithPageNumber(line) == regex, "\(line.debugDescription)")
        }
        let rejected = ["", "   ", "Hello world", "12", "Wisdom", "Chapter 3x", "Title ....", "12345 words", "Part1"]
        for line in rejected { #expect(!TOCLocator.canEndWithPageNumber(line), "\(line.debugDescription)") }
        let accepted = ["Introduction ........ 1", "Preface\txii", "Chapter 3", "Words ending in d", "Words ending in m", "Gold\u{2026}7", "Title  4  "]
        for line in accepted { #expect(TOCLocator.canEndWithPageNumber(line), "\(line.debugDescription)") }
    }
}
