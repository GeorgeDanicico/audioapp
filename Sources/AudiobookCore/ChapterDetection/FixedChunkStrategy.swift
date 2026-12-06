import Foundation

/// Fallback strategy: starts a new section every `pagesPerChunk` pages, at the first line of the page.
/// Titles are "Part 1", "Part 2", and so on. Positions are estimates, so `match` is `.estimated`.
///
/// Always returns a result (it is the last resort in `ChapterDetector.default`):
/// - A document with pages gets one start per chunk (page 0, N, 2N, ...), so 1 page gives one part,
///   and 21 pages with N = 20 give two parts.
/// - A document with no pages gets an empty `starts` list and a warning.
/// - `pagesPerChunk` below 1 is treated as 1.
public struct FixedChunkStrategy: ChapterStrategy {
    public var pagesPerChunk: Int

    public init(pagesPerChunk: Int = 20) {
        self.pagesPerChunk = max(1, pagesPerChunk)
    }

    public func findStarts(in document: ExtractedDocument) -> StrategyResult? {
        let pageCount = document.pages.count
        guard pageCount > 0 else {
            return StrategyResult(starts: [], method: .fixedChunks,
                                  warnings: ["The document has no pages, so there are no parts."])
        }
        let starts = Array(stride(from: 0, to: pageCount, by: pagesPerChunk)).enumerated().map { i, page in
            ChapterStart(title: "Part \(i + 1)",
                         position: TextPosition(pageIndex: page, lineIndex: 0),
                         headingLines: 0,
                         match: .estimated)
        }
        return StrategyResult(starts: starts, method: .fixedChunks)
    }
}
