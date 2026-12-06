import CoreGraphics
import Testing
import Foundation
@testable import AudiobookCore

@Test func stringLiteralsBecomePagesAndLines() {
    let doc = DocumentBuilder.document(pages: [["Contents", "Chapter 1 ..... 7"], ["Intro", "Body text", "More"], []])
    #expect(doc.pages.count == 3)
    #expect(doc.pages.map { $0.lines.count } == [2, 3, 0])
    #expect(doc.pages[1].lines.map(\.text) == ["Intro", "Body text", "More"])
    #expect(doc.pages.enumerated().allSatisfy { $0.offset == $0.element.pageIndex })
    for page in doc.pages {
        #expect(page.lines.enumerated().allSatisfy { $0.offset == $0.element.lineIndex && $0.element.pageIndex == page.pageIndex })
    }
}

@Test func rangesPointIntoPageText() {
    let doc = DocumentBuilder.document(pages: [["Héllo wörld", "Second", "ab"]])
    let page = doc.pages[0]
    let ns = page.text as NSString
    #expect(page.text == "Héllo wörld\nSecond\nab")
    for line in page.lines {
        let range = NSRange(location: line.rangeLocation, length: line.rangeLength)
        #expect(ns.substring(with: range) == line.text)
        #expect(line.rawText == line.text)
    }
}

@Test func defaultsAreBodyTextOnRegularPages() {
    let doc = DocumentBuilder.document(pages: [["One", "Two", "Three"]])
    let page = doc.pages[0]
    #expect(page.width == 600)
    #expect(page.height == 800)
    #expect(page.lines.allSatisfy { $0.fontSize == 11 && !$0.isBold && $0.fontName == nil })
    #expect(page.lines.allSatisfy { $0.removedFootnoteMarkers.isEmpty })
    let boxes = page.lines.compactMap(\.bounds)
    #expect(boxes.count == 3)
    #expect(boxes[0].minY == CGFloat(DocumentBuilder.topMargin))
    #expect(boxes.allSatisfy { $0.minX == CGFloat(DocumentBuilder.sideMargin) })
    // Top to bottom, no overlap, with the same spacing between body lines.
    for i in 1..<boxes.count {
        #expect(boxes[i].minY >= boxes[i - 1].maxY)
    }
    #expect(abs((boxes[1].minY - boxes[0].minY) - (boxes[2].minY - boxes[1].minY)) < 0.0001)
}

@Test func fontBoldAndPositionOverrides() {
    let doc = DocumentBuilder.document(pages: [[
        "Intro",
        Line("CHAPTER 1").heading(size: 18).bold.at(y: 200),
        "After the heading",
    ]])
    let lines = doc.pages[0].lines
    #expect(lines[0].fontSize == 11)
    #expect(lines[1].fontSize == 18)
    #expect(lines[1].isBold)
    #expect(!lines[0].isBold && !lines[2].isBold)
    #expect(lines[1].bounds?.minY == 200)
    // The flow continues below an explicit position.
    let expectedNext = 200 + 18 * DocumentBuilder.lineHeightFactor + 18 * DocumentBuilder.gapFactor
    #expect(lines[2].bounds?.minY == CGFloat(expectedNext))
}

@Test func headingsGetExtraSpaceAboveUnlessPositioned() {
    let doc = DocumentBuilder.document(pages: [["Body one", Line("Heading").heading(size: 18), "Body two"]])
    let boxes = doc.pages[0].lines.compactMap(\.bounds)

    let headingGap = boxes[1].minY - boxes[0].maxY
    #expect(headingGap > CGFloat(DocumentBuilder.headingGapAbove))
}

@Test func indentMovesTheLeftEdge() {
    let doc = DocumentBuilder.document(pages: [["Level 0", Line("Level 1").indented(by: 20)]])
    let boxes = doc.pages[0].lines.compactMap(\.bounds)
    #expect(boxes[0].minX == CGFloat(DocumentBuilder.sideMargin))
    #expect(boxes[1].minX == CGFloat(DocumentBuilder.sideMargin + 20))
}

@Test func customPageSize() {
    let doc = DocumentBuilder.document(pages: [["A"]], pageWidth: 400, pageHeight: 500)
    #expect(doc.pages[0].width == 400)
    #expect(doc.pages[0].height == 500)
}

@Test func bodyFontSizeIsTheMostCommonSize() {
    let doc = DocumentBuilder.document(pages: [["Plain body text here", "and more of it"]])
    #expect(doc.bodyFontSize == 11)
    #expect(doc.bodyFontSize == DocumentBuilder.bodyFontSize)
}

@Test func bodyFontSizeIsWeightedByCharacters() {
    // One 20 pt line of 11 characters against 5 characters of body text: 20 pt wins.
    let headingHeavy = DocumentBuilder.document(pages: [[Line("CHAPTER ONE").heading(size: 20), "short"]])
    #expect(headingHeavy.bodyFontSize == 20)
    // A short heading against a lot of body text: body size wins.
    let bodyHeavy = DocumentBuilder.document(pages: [[Line("Hi").heading(size: 20), "a much longer line of body text"]])
    #expect(bodyHeavy.bodyFontSize == 11)
}

@Test func bodyFontSizeWithoutTextFallsBackToTwelve() {
    let doc = DocumentBuilder.document(pages: [[], []])
    #expect(doc.bodyFontSize == 12)
}

// MARK: - Layout pages (PageBuilder)

@Test func layoutPagesDefaultToSixByNineInches() {
    let doc = DocumentBuilder.document(layoutPages: [PageBuilder(), PageBuilder(width: 500, height: 700)])
    #expect(doc.pages.map(\.pageIndex) == [0, 1])
    #expect(doc.pages[0].width == 432 && doc.pages[0].height == 648)
    #expect(doc.pages[1].width == 500 && doc.pages[1].height == 700)
    #expect(doc.pages[0].lines.isEmpty)
}

@Test func paragraphLinesFollowPitchAndColumn() {
    var page = PageBuilder()
    let next = page.paragraph(PageBuilder.filler(4), top: 100, pitch: 14)
    let lines = DocumentBuilder.document(layoutPages: [page]).pages[0].lines
    let boxes = lines.compactMap(\.bounds)
    #expect(lines.map(\.text) == PageBuilder.filler(4))
    #expect(boxes.map(\.minY) == [100, 114, 128, 142])
    #expect(boxes.allSatisfy { $0.minX == 72 && $0.width == 288 })
    #expect(next == 156)
    #expect(lines.allSatisfy { $0.fontSize == 11 && !$0.isBold })
}

@Test func firstLineIndentAndShortLastLine() {
    var page = PageBuilder()
    page.paragraph(PageBuilder.filler(3), top: 100, firstLineIndent: 20, lastLineWidth: 120)
    let boxes = DocumentBuilder.document(layoutPages: [page]).pages[0].lines.compactMap(\.bounds)
    #expect(boxes.count == 3)
    // The indented first line starts 20 pt in and keeps the same right edge.
    #expect(boxes[0].minX == 92)
    #expect(boxes[0].maxX == 360)
    #expect(boxes[1].minX == 72 && boxes[1].width == 288)
    #expect(boxes[2].minX == 72 && boxes[2].width == 120)
}

@Test func headerAndPageNumberSitInTheirZones() {
    var page = PageBuilder()
    page.paragraph(PageBuilder.filler(2), top: 100)
    page.pageNumber("12")
    page.header("BOOK TITLE")
    let lines = DocumentBuilder.document(layoutPages: [page]).pages[0].lines
    // Reading order puts the header first and the page number last, whatever the call order.
    #expect(lines.map(\.text) == ["BOOK TITLE", "Body line 1", "Body line 2", "12"])
    #expect(lines.map(\.lineIndex) == [0, 1, 2, 3])
    let boxes = lines.compactMap(\.bounds)
    let height = Double(page.height)
    #expect(Double(boxes[0].minY) < 0.09 * height) // top zone
    #expect(Double(boxes[3].minY) > 0.91 * height) // bottom zone
    #expect(lines[0].fontSize == 9)
    // The page number is centered on the page.
    #expect(abs(boxes[3].midX - 216) < 0.01)
}

@Test func footnoteBlockIsSmallAndNearTheBottom() {
    var page = PageBuilder()
    page.paragraph(PageBuilder.filler(20), top: 100) // last body line top: 385
    page.footnotes(["1 First note.", "2 Second note."])
    let lines = DocumentBuilder.document(layoutPages: [page]).pages[0].lines
    let notes = lines.filter { $0.text.hasPrefix("1 ") || $0.text.hasPrefix("2 ") }
    #expect(notes.count == 2)
    #expect(notes.allSatisfy { $0.fontSize == 7.5 && $0.fontSize < 0.85 * DocumentBuilder.bodyFontSize })
    let bottomZoneStart = 0.6 * Double(page.height)
    #expect(notes.allSatisfy { Double($0.bounds?.minY ?? 0) > bottomZoneStart })
    // Below the last body line, and the block ends above the bottom edge.
    let lastBodyTop = lines.first { $0.text == "Body line 20" }?.bounds?.minY ?? 0
    #expect(notes.allSatisfy { ($0.bounds?.minY ?? 0) > lastBodyTop })
    #expect(notes.allSatisfy { Double($0.bounds?.maxY ?? 0) < Double(page.height) })
}

@Test func headingIsLargerAndBold() {
    var page = PageBuilder()
    page.heading("CHAPTER ONE", y: 150)
    let line = DocumentBuilder.document(layoutPages: [page]).pages[0].lines[0]
    #expect(line.fontSize == 16)
    #expect(line.isBold)
    #expect(line.bounds?.minY == 150)
}

@Test func centeredLineIsCenteredOnThePage() {
    var page = PageBuilder()
    page.centered("Interlude", y: 300)
    let box = DocumentBuilder.document(layoutPages: [page]).pages[0].lines[0].bounds
    #expect(abs((box?.midX ?? 0) - 216) < 0.01)
}

@Test func layoutLinesAreNumberedInReadingOrder() {
    var page = PageBuilder()
    page.pageNumber("3")                       // bottom, added first
    page.line("Right", y: 200, x: 300, width: 100)
    page.line("Left", y: 200, x: 72, width: 100) // same row: left before right
    page.header("TOP")
    page.line("Lower", y: 400)
    let doc = DocumentBuilder.document(layoutPages: [page])
    let pageText = doc.pages[0]
    #expect(pageText.lines.map(\.text) == ["TOP", "Left", "Right", "Lower", "3"])
    #expect(pageText.lines.map(\.lineIndex) == [0, 1, 2, 3, 4])
    #expect(pageText.lines.allSatisfy { $0.pageIndex == 0 })
    #expect(pageText.text == "TOP\nLeft\nRight\nLower\n3")
    let ns = pageText.text as NSString
    for line in pageText.lines {
        let range = NSRange(location: line.rangeLocation, length: line.rangeLength)
        #expect(ns.substring(with: range) == line.text)
    }
}

@Test func layoutDocumentBodySizeAndPageIndexes() {
    var first = PageBuilder()
    first.heading("CHAPTER", y: 100)
    first.paragraph(PageBuilder.filler(10), top: 150)
    let second = PageBuilder()
    let doc = DocumentBuilder.document(layoutPages: [first, second])
    #expect(doc.bodyFontSize == 11)
    #expect(doc.pages.count == 2)
    #expect(doc.pages[0].lines.count == 11)
    #expect(doc.pages[1].lines.isEmpty)
    #expect(doc.pages.enumerated().allSatisfy { $0.offset == $0.element.pageIndex })
}
