import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

@Suite struct TOCParserTests {
    private func parse(_ lines: [Line]) -> [TOCEntry] {
        TOCParser.parse(pages: DocumentBuilder.document(pages: [lines]).pages)
    }
    private func pairs(_ e: [TOCEntry]) -> [String] { e.map { "\($0.title)|\($0.printedPage.map(String.init) ?? "-")" } }

    @Test func dotLeaders() {
        #expect(pairs(parse(["Introduction ........ 1", "Chapter 1: Beginnings . . . . . 17"]))
                == ["Introduction|1", "Chapter 1: Beginnings|17"])
    }

    @Test func ellipsisTabAndSpaces() {
        #expect(pairs(parse(["Alpha …… 3", "Beta\t12", "Gamma    45", "Delta 99"]))
                == ["Alpha|3", "Beta|12", "Gamma|45", "Delta|99"])
    }

    @Test func numberFirst() {
        let e = parse(["7  Chapter One", "19 Chapter Two", "1. Chapter Three"])
        #expect(pairs(e) == ["Chapter One|7", "Chapter Two|19", "Chapter Three|1"])
    }

    @Test func numberFirstRunIsChapterNumbersNotPages() {
        for lines: [Line] in [["1 Introduction", "2 Methods", "3 Results", "4 Discussion"],
                              ["1. Introduction", "2. Methods", "3. Results", "4. Discussion"]] {
            let e = parse(lines)
            #expect(e.map(\.title) == ["Introduction", "Methods", "Results", "Discussion"])
            #expect(e.allSatisfy { $0.printedPage == nil && $0.printedLabel == nil })
        }
    }

    @Test func numberFirstWithTrailingPageStillUsesIt() {
        let e = parse(["3 Introduction", "15 Methods", "27 Results", "Notes ..... 40", "1 Intro ..... 9"])
        #expect(pairs(e) == ["Introduction|3", "Methods|15", "Results|27", "Notes|40", "1 Intro|9"])
    }

    @Test func titleStartingWithNumberStaysWhenLeadersUsed() {
        #expect(pairs(parse(["10 Things I Learned ..... 5", "Another Title ..... 9"]))
                == ["10 Things I Learned|5", "Another Title|9"])
    }

    @Test func romanNumeralsKeepLabelOnly() {
        let e = parse(["Preface ..... xi", "Foreword ..... iv", "Chapter 1 ..... 1"])
        #expect(e.map(\.printedPage) == [nil, nil, 1])
        #expect(e.map(\.printedLabel) == ["xi", "iv", "1"])
        #expect(e.map(\.title) == ["Preface", "Foreword", "Chapter 1"])
    }

    @Test func noNumber() {
        let e = parse(["Dedication", "Chapter 1 ..... 3"])
        #expect(e.map(\.title) == ["Dedication", "Chapter 1"])
        #expect(e[0].printedPage == nil && e[0].printedLabel == nil)
    }

    @Test func chapterPrefixAndLabelWordKept() {
        #expect(pairs(parse(["Chapter 3: Arrival ..... 33", "Chapter 4"])) == ["Chapter 3: Arrival|33", "Chapter 4|-"])
    }

    @Test func wrappedTitleJoins() {
        let e = parse(["Chapter 6: The Inner Citadel", Line("of the Mind ..... 7").indented(by: 18), "Notes ..... 8"])
        #expect(pairs(e) == ["Chapter 6: The Inner Citadel of the Mind|7", "Notes|8"])
        #expect(e[0].level == 0 && e[0].endPosition.lineIndex == 1)
    }

    @Test func wrappedTitleCapitalizedContinuationJoins() {
        let e = parse(["Chapter 2: The Long Road", Line("Home Again ..... 20").indented(by: 18), "Chapter 3: Rest ..... 30"])
        #expect(pairs(e) == ["Chapter 2: The Long Road Home Again|20", "Chapter 3: Rest|30"])
    }

    @Test func trailingColonJoinsEvenIfSameIndent() {
        #expect(pairs(parse(["Chapter 3:", "On Life ..... 4"])) == ["Chapter 3: On Life|4"])
    }

    @Test func partTitleNotJoinedWhenEntriesAreIndented() {
        let e = parse(["Part One: Fear", Line("Chapter 1 ..... 3").indented(by: 18), Line("Chapter 2 ..... 9").indented(by: 18)])
        #expect(pairs(e) == ["Part One: Fear|-", "Chapter 1|3", "Chapter 2|9"])
        #expect(e.map(\.level) == [0, 1, 1])
    }

    @Test func partTitleNotJoinedWhenBold() {
        let e = parse([Line("Fear").bold, "Chapter 1 ..... 3"])
        #expect(pairs(e) == ["Fear|-", "Chapter 1|3"])
    }

    @Test func partTitleNotJoinedWhenFlat() {
        let e = parse(["Part Two", "Chapter 4 ..... 40"])
        #expect(pairs(e) == ["Part Two|-", "Chapter 4|40"])
    }

    @Test func nextLineIndentedLessDoesNotJoin() {
        let e = parse([Line("Chapter 1 setup").indented(by: 18), "Epilogue ..... 50"])
        #expect(pairs(e) == ["Chapter 1 setup|-", "Epilogue|50"])
    }

    @Test func levelsByIndentWrapDoesNotAddLevel() {
        let e = parse([
            "Part One ..... 1",
            Line("Chapter 1 ..... 3").indented(by: 20),
            Line("Section A ..... 4").indented(by: 40),
            Line("A very long section title that").indented(by: 40),
            Line("wraps around ..... 6").indented(by: 60),
            "Part Two ..... 30",
        ])
        #expect(e.map(\.level) == [0, 1, 2, 2, 0])
        #expect(e[3].title == "A very long section title that wraps around")
    }

    @Test func skipsHeadingsFootersAndEmptyLines() {
        let doc = DocumentBuilder.document(pages: [
            [Line("Table of Contents").heading(size: 18), "", "Intro ..... 1", "iv"],
            [Line("Contents (continued)").heading(size: 18), "Notes ..... 8", "— v —", "  ", "7"],
        ])
        let e = TOCParser.parse(document: doc, tocPages: [0, 1])
        #expect(pairs(e) == ["Intro|1", "Notes|8"])
        #expect(e[1].position == TextPosition(pageIndex: 1, lineIndex: 1))
    }

    @Test func romanOnlyTitleIsNotAFooter() {
        #expect(pairs(parse(["Mix ..... 3", "Civil", "Index ..... 9"])).contains("Civil|-"))
    }

    @Test func tocOffsetFixture() throws {
        let pdf = try #require(PDFDocument(url: Fixture.tocOffset.url))
        let doc = LineExtractor().extract(pdf)
        let e = TOCParser.parse(document: doc, tocPages: [3, 4])
        #expect(pairs(e) == [
            "Introduction|1", "Chapter 1: What I Owe to Others|2", "Chapter 2: The Morning Resolve|2",
            "Chapter 3: On the Shortness of Life|4", "Chapter 4: The Ruling Faculty|5",
            "Chapter 5: Of the Common Nature|5", "Chapter 6: The Inner Citadel of the Mind|7", "Notes|8", "Index|9",
        ])
        #expect(Set(e.map(\.level)).count == 1)
    }

    @Test func levelsAreMeasuredPerContentsPage() {
        let page1: [Line] = ["Part One ..... 1", Line("Alpha ..... 1").indented(by: 20), Line("Bravo ..... 5").indented(by: 20)]
        let page2: [Line] = [Line("Part Two ..... 9").indented(by: 8), Line("Charlie ..... 9").indented(by: 28),
                             Line("Delta ..... 13").indented(by: 28)]
        let doc = DocumentBuilder.document(pages: [page1, page2])
        let e = TOCParser.parse(pages: doc.pages)
        #expect(e.map(\.level) == [0, 1, 1, 0, 1, 1])
    }

    private func levels(_ pages: [[Line]]) -> [Int] { TOCParser.parse(pages: DocumentBuilder.document(pages: pages).pages).map(\.level) }

    @Test func continuationPageWithoutTopLevelEntryKeepsItsDepth() {
        // Part One's entries continue on page 2, which has no level-0 entry.
        let page1: [Line] = ["Part One ..... 1", Line("Alpha ..... 1").indented(by: 20), Line("Kilo ..... 2").indented(by: 40)]
        let page2: [Line] = [Line("Bravo ..... 5").indented(by: 20), Line("Lima ..... 6").indented(by: 40),
                             Line("Charlie ..... 9").indented(by: 20)]
        #expect(levels([page1, page2]) == [0, 1, 2, 1, 2, 1])
        // Only sections on page 2, then a chapter on page 3.
        let p1: [Line] = ["Alpha Chapter ..... 1", Line("Sec a ..... 2").indented(by: 20)]
        let p2: [Line] = [Line("Sec b ..... 3").indented(by: 20), Line("Sec c ..... 4").indented(by: 20)]
        let p3: [Line] = ["Bravo Chapter ..... 9"]
        #expect(levels([p1, p2, p3]) == [0, 1, 1, 1, 0])
    }

    @Test func shiftedContinuationPageKeepsItsDepth() {
        let page1: [Line] = ["Part One ..... 1", Line("Alpha ..... 1").indented(by: 20)]
        let page2: [Line] = [Line("Bravo ..... 5").indented(by: 28), Line("Charlie ..... 9").indented(by: 28)]
        #expect(levels([page1, page2]) == [0, 1, 1, 1])
    }
}
