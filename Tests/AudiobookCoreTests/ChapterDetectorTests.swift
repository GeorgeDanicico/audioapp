import Testing
import Foundation
@testable import AudiobookCore

private struct StubStrategy: ChapterStrategy {
    var result: StrategyResult?
    func findStarts(in document: ExtractedDocument) -> StrategyResult? { result }
}

private func makeDocument(pages: [[String]]) -> ExtractedDocument {
    let pageTexts = pages.enumerated().map { p, lines in
        PageText(pageIndex: p, width: 600, height: 800, text: lines.joined(separator: "\n"),
                 lines: lines.enumerated().map { l, t in
                     LineRecord(pageIndex: p, lineIndex: l, rangeLocation: 0, rangeLength: t.count,
                                rawText: t, text: t, fontSize: 12, isBold: false)
                 })
    }
    return ExtractedDocument(pages: pageTexts, bodyFontSize: 12)
}

private func start(_ title: String, _ page: Int, _ line: Int = 0) -> ChapterStart {
    ChapterStart(title: title, position: TextPosition(pageIndex: page, lineIndex: line), match: .exact)
}

@Test func textPositionOrdering() {
    let a = TextPosition(pageIndex: 1, lineIndex: 5)
    let b = TextPosition(pageIndex: 2, lineIndex: 0)
    let c = TextPosition(pageIndex: 2, lineIndex: 3)
    #expect(a < b)
    #expect(b < c)
    #expect(!(c < a))
    #expect([c, a, b].sorted() == [a, b, c])
}

@Test func detectorBuildsRangesFromStubStrategy() {
    // Sections need at least 100 characters of text after the heading, or RangeBuilder merges them.
    let filler = String(repeating: "lorem ipsum ", count: 10) // 20 words
    let doc = makeDocument(pages: [["One", filler], [filler], ["Two", filler]])
    let strategy = StubStrategy(result: StrategyResult(
        starts: [start("One", 0), start("Two", 2)], method: .tableOfContents, tocPages: [0], pageOffset: 3, warnings: ["w"]))
    let result = ChapterDetector(strategies: [strategy]).detect(doc)
    #expect(result.method == .tableOfContents)
    #expect(result.tocPages == [0])
    #expect(result.pageOffset == 3)
    #expect(result.warnings == ["w"])
    #expect(result.chapters.map(\.title) == ["One", "Two"])
    #expect(result.chapters[0].end == result.chapters[1].start)
    #expect(result.chapters[1].end == TextPosition(pageIndex: 3, lineIndex: 0))
    #expect(result.chapters[0].wordCount == 41)
    #expect(result.chapters[0].kind == .body)
}

@Test func firstNonNilStrategyWins() {
    let doc = makeDocument(pages: [["A"], ["B"]])
    let skip = StubStrategy(result: nil)
    let first = StubStrategy(result: StrategyResult(starts: [start("First", 0)], method: .tableOfContents))
    let second = StubStrategy(result: StrategyResult(starts: [start("Second", 0)], method: .fixedChunks))
    let result = ChapterDetector(strategies: [skip, first, second]).detect(doc)
    #expect(result.chapters.map(\.title) == ["First"])
    #expect(result.method == .tableOfContents)
}

@Test func noStrategyGivesEmptyResultWithWarning() {
    let doc = makeDocument(pages: [["A"]])
    let result = ChapterDetector(strategies: [StubStrategy(result: nil)]).detect(doc)
    #expect(result.chapters.isEmpty)
    #expect(!result.warnings.isEmpty)
}
