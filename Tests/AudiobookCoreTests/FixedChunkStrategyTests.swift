import Testing
import Foundation
@testable import AudiobookCore

private func makeDocument(pageCount: Int) -> ExtractedDocument {
    let pages = (0..<pageCount).map { p in
        let lines = ["Page \(p) first line", "Page \(p) second line"]
        return PageText(pageIndex: p, width: 600, height: 800, text: lines.joined(separator: "\n"),
                        lines: lines.enumerated().map { l, t in
                            LineRecord(pageIndex: p, lineIndex: l, rangeLocation: 0, rangeLength: t.count,
                                       rawText: t, text: t, fontSize: 12, isBold: false)
                        })
    }
    return ExtractedDocument(pages: pages, bodyFontSize: 12)
}

private func expectChunks(pageCount: Int, expectedCount: Int) {
    let result = FixedChunkStrategy().findStarts(in: makeDocument(pageCount: pageCount))
    #expect(result != nil)
    guard let result else { return }
    #expect(result.method == .fixedChunks)
    #expect(result.starts.count == expectedCount)
    #expect(result.starts.map(\.title) == (0..<expectedCount).map { "Part \($0 + 1)" })
    #expect(result.starts.map(\.position) == (0..<expectedCount).map { TextPosition(pageIndex: $0 * 20, lineIndex: 0) })
    #expect(result.starts.allSatisfy { $0.match == .estimated })
    #expect(result.starts.allSatisfy { $0.tocLabel == nil && $0.headingLines == 0 })
    #expect(result.starts == result.starts.sorted { $0.position < $1.position })
}

@Test func onePageGivesOnePart() {
    expectChunks(pageCount: 1, expectedCount: 1)
}

@Test func twentyPagesGivesOnePart() {
    expectChunks(pageCount: 20, expectedCount: 1)
}

@Test func twentyOnePagesGivesTwoParts() {
    expectChunks(pageCount: 21, expectedCount: 2)
    let result = FixedChunkStrategy().findStarts(in: makeDocument(pageCount: 21))
    #expect(result?.starts.last?.position == TextPosition(pageIndex: 20, lineIndex: 0))
}

@Test func threeHundredPagesGivesFifteenParts() {
    expectChunks(pageCount: 300, expectedCount: 15)
    let result = FixedChunkStrategy().findStarts(in: makeDocument(pageCount: 300))
    #expect(result?.starts.last?.title == "Part 15")
    #expect(result?.starts.last?.position == TextPosition(pageIndex: 280, lineIndex: 0))
}

@Test func customChunkSize() {
    let result = FixedChunkStrategy(pagesPerChunk: 5).findStarts(in: makeDocument(pageCount: 12))
    #expect(result?.starts.map(\.position.pageIndex) == [0, 5, 10])
    #expect(result?.starts.map(\.title) == ["Part 1", "Part 2", "Part 3"])
}

@Test func chunkSizeBelowOneIsTreatedAsOne() {
    let strategy = FixedChunkStrategy(pagesPerChunk: 0)
    #expect(strategy.pagesPerChunk == 1)
    let result = strategy.findStarts(in: makeDocument(pageCount: 3))
    #expect(result?.starts.map(\.position.pageIndex) == [0, 1, 2])
}

@Test func zeroPagesGivesEmptyResultWithWarning() {
    let result = FixedChunkStrategy().findStarts(in: makeDocument(pageCount: 0))
    #expect(result != nil)
    #expect(result?.starts.isEmpty == true)
    #expect(result?.method == .fixedChunks)
    #expect(result?.warnings.isEmpty == false)
}
