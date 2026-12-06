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
}
