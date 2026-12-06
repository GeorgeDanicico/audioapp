import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

/// A body line of about 120 characters (20 words).
private let long: Line = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon"

private func st(_ title: String, _ page: Int, _ line: Int = 0, heading: Int = 1,
                match: MatchQuality = .exact) -> ChapterStart {
    ChapterStart(title: title, position: TextPosition(pageIndex: page, lineIndex: line),
                 headingLines: heading, match: match)
}

private func pos(_ p: Int, _ l: Int = 0) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }

private func build(_ starts: [ChapterStart], _ pages: [[Line]]) -> [DetectedChapter] {
    RangeBuilder.build(starts: starts, document: DocumentBuilder.document(pages: pages))
}

@Test func endsAreNextStartAndLastEndsAtBookEnd() {
    let pages: [[Line]] = [["Chapter 1", long, long], [long, long], ["Chapter 2", long], [long]]
    let result = build([st("Chapter 1", 0), st("Chapter 2", 2)], pages)
    #expect(result.count == 2)
    #expect(result[0].start == pos(0))
    #expect(result[0].end == pos(2))
    #expect(result[1].start == pos(2))
    #expect(result[1].end == pos(4))
}

@Test func linesBeforeFirstStartBecomeFrontMatter() {
    let pages: [[Line]] = [["Some Book", "by Someone"], ["Chapter 1", long, long]]
    let result = build([st("Chapter 1", 1)], pages)
    #expect(result.map(\.title) == ["Front matter", "Chapter 1"])
    #expect(result[0].start == pos(0))
    #expect(result[0].end == pos(1))
    #expect(result[0].kind == .front)
    #expect(result[0].headingLines == 0)
    #expect(result[0].match == .estimated)
    #expect(result[1].kind == .body)
}

@Test func midPageFirstStartAlsoGivesFrontMatter() {
    let pages: [[Line]] = [["intro line", "Chapter 1", long, long]]
    let result = build([st("Chapter 1", 0, 1)], pages)
    #expect(result.count == 2)
    #expect(result[0].end == pos(0, 1))
}

@Test func noFrontMatterWhenFirstStartIsOrigin() {
    let result = build([st("Chapter 1", 0)], [["Chapter 1", long, long]])
    #expect(result.map(\.title) == ["Chapter 1"])
}

@Test func noStartsGivesOneFullTextSection() {
    let result = build([], [[long], [long]])
    #expect(result.count == 1)
    #expect(result[0].title == "Full text")
    #expect(result[0].start == pos(0))
    #expect(result[0].end == pos(2))
    #expect(result[0].kind == .body)
    #expect(result[0].headingLines == 0)
}

@Test func emptyDocumentGivesNothing() {
    #expect(RangeBuilder.build(starts: [st("A", 0)], document: ExtractedDocument(pages: [], bodyFontSize: 12)).isEmpty)
}

@Test func headingOnlyMiddleSectionMergesIntoNextKeepingItsHeadingInfo() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Part Two", "42"], ["Chapter 3", long, long]]
    let r = RangeBuilder.buildWithWarnings(
        starts: [st("Chapter 1", 0), st("Part Two", 1), st("Chapter 3", 2)],
        document: DocumentBuilder.document(pages: pages))
    let result = r.chapters
    #expect(result.map(\.title) == ["Chapter 1", "Chapter 3"])
    #expect(result[0].end == pos(2 - 1))
    #expect(result[1].start == pos(1))
    #expect(result[1].end == pos(3))
    #expect(result[1].headingLines == 3)     // "Part Two", "42", "Chapter 3"
    #expect(result[1].match == .exact)
    #expect(r.warnings == ["Merged short section 'Part Two' into 'Chapter 3'"])
}

@Test func shortSectionWithFoundHeadingAndRealBodyStaysStandalone() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Chapter 2", "a short little body"], ["Chapter 3", long, long]]
    let result = build([st("Chapter 1", 0), st("Chapter 2", 1), st("Chapter 3", 2)], pages)
    #expect(result.map(\.title) == ["Chapter 1", "Chapter 2", "Chapter 3"])
}

@Test func partTitlePageMergesIntoChapterOneNotIntroduction() {
    let pages: [[Line]] = [["Introduction", long, long], ["Part One: Fear"], ["Chapter 1", long, long]]
    let result = build([st("Introduction", 0), st("Part One: Fear", 1), st("Chapter 1", 2, match: .fuzzy)], pages)
    #expect(result.map(\.title) == ["Introduction", "Chapter 1"])
    #expect(result[0].end == pos(1))
    #expect(result[1].start == pos(1))
    #expect(result[1].headingLines == 2)
    #expect(result[1].match == .fuzzy)
}

@Test func partTitleBeforeExcludedSectionDoesNotJoinIt() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Part Two"], ["Notes", long, long]]
    let result = build([st("Chapter 1", 0), st("Part Two", 1), st("Notes", 2)], pages)
    // Body part title merges into the previous body chapter, never into the excluded Notes.
    #expect(result.map(\.title) == ["Chapter 1", "Notes"])
    #expect(result.map(\.kind) == [.body, .back])
    #expect(result[0].end == pos(2))
    #expect(result[1].headingLines == 1)
}

@Test func headingOnlySectionAtEndOfBookMergesIntoPrevious() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Chapter 2", long, long], ["Part Three", "12"]]
    let result = build([st("Chapter 1", 0), st("Chapter 2", 1), st("Part Three", 2)], pages)
    #expect(result.map(\.title) == ["Chapter 1", "Chapter 2"])
    #expect(result[1].end == pos(3))
    #expect(result[1].headingLines == 1)
}

@Test func tinyEstimatedSectionKeepsOldRule() {
    // No found heading: previous same kind first.
    let a = build([st("Part 1", 0, heading: 0, match: .estimated), st("Part 2", 1, heading: 0, match: .estimated)],
                  [[long, long], ["x"]])
    #expect(a.map(\.title) == ["Part 1"])
    // First section tiny, next same kind: next gets headingLines 0 and .estimated.
    let b = build([st("Part 1", 0, heading: 0, match: .estimated), st("Chapter 2", 1)], [["x"], ["Chapter 2", long, long]])
    #expect(b.map(\.title) == ["Chapter 2"])
    #expect(b[0].headingLines == 0)
    #expect(b[0].match == .estimated)
    #expect(b[0].start == pos(0))
}

@Test func fixtureTocOffsetKeepsAllTenSections() throws {
    let url = try #require(Fixture.tocOffset.expectedJSONURL)
    let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let secs = try #require(root["sections"] as? [[String: Any]])
    var expected: [(String, TextPosition, Int)] = []
    for s in secs {
        let p = s["start"] as! [String: Int]
        expected.append((s["title"] as! String, pos(p["pageIndex"]!, p["lineIndex"]!), s["headingLines"] as! Int))
    }
    let pdf = try #require(PDFDocument(url: Fixture.tocOffset.url))
    let doc = LineExtractor().extract(pdf)
    let starts = expected.dropFirst().map {
        ChapterStart(title: $0.0, position: $0.1, headingLines: $0.2, match: .exact)
    }
    let result = RangeBuilder.build(starts: Array(starts), document: doc)
    #expect(result.map(\.title) == expected.map(\.0))
    #expect(result.map(\.start) == expected.map(\.1))
    #expect(result.map(\.headingLines) == expected.map(\.2))
}

@Test func tinyLastSectionMergesIntoPrevious() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Chapter 2", "bye"]]
    let result = build([st("Chapter 1", 0), st("Chapter 2", 1)], pages)
    #expect(result.map(\.title) == ["Chapter 1"])
    #expect(result[0].end == pos(2))
}

@Test func runOfTinySectionsCollapses() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Chapter 2", "a"], ["Chapter 3", "b"], ["Chapter 4", "c"]]
    let result = build((0..<4).map { st("Chapter \($0 + 1)", $0) }, pages)
    #expect(result.count == 1)
    #expect(result[0].end == pos(4))
}

@Test func tinyDedicationDoesNotMakeChapterOneExcluded() {
    let pages: [[Line]] = [["Dedication", "For Mum"], ["Chapter 1", long, long]]
    // Dedication is front, Chapter 1 is body: no merge across kinds.
    let result = build([st("Dedication", 0), st("Chapter 1", 1)], pages)
    #expect(result.map(\.title) == ["Dedication", "Chapter 1"])
    #expect(result.map(\.kind) == [.front, .body])
    #expect(result[1].headingLines == 1)
}

@Test func tinyBodySectionNextToExcludedStaysIncluded() {
    let pages: [[Line]] = [["Notes", long, long], ["Chapter 9", "tiny"], ["Index", long, long]]
    let result = build([st("Notes", 0), st("Chapter 9", 1), st("Index", 2)], pages)
    #expect(result.map(\.title) == ["Notes", "Chapter 9", "Index"])
    #expect(result.map(\.kind) == [.back, .body, .back])
}

@Test func tinyExcludedSectionMergesIntoExcludedNeighbour() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Index", long, long], ["Credits", "tiny"]]
    let result = build([st("Chapter 1", 0), st("Index", 1), st("Credits", 2)], pages)
    #expect(result.map(\.title) == ["Chapter 1", "Index"])
    #expect(result[1].kind == .back)
    #expect(result[1].end == pos(3))
}

@Test func tinyFrontMatterBeforeFrontSectionMerges() {
    let pages: [[Line]] = [["Title"], ["Contents", long, long], ["Chapter 1", long, long]]
    let result = build([st("Contents", 1), st("Chapter 1", 2)], pages)
    #expect(result.map(\.title) == ["Contents", "Chapter 1"])
    #expect(result[0].start == pos(0))
    #expect(result[0].kind == .front)
}

@Test func previewSkipsHeadingLines() {
    let pages: [[Line]] = [["CHAPTER 3", "The Long Road", Line("It was a dark night. " + String(repeating: "word ", count: 40))]]
    let result = build([st("The Long Road", 0, heading: 2)], pages)
    #expect(result[0].preview.hasPrefix("It was a dark night. word word"))
    #expect(result[0].preview.hasSuffix("…"))
    #expect(result[0].preview.count <= 81)
    #expect(!result[0].preview.contains("CHAPTER"))
}

@Test func previewWithZeroHeadingLinesStartsAtFirstLine() {
    let result = build([st("Part 1", 0, heading: 0, match: .estimated)], [["Short opening line.", long, long]])
    #expect(result[0].preview.hasPrefix("Short opening line. alpha beta"))
    #expect(result[0].preview.hasSuffix("…"))
}

@Test func shortSectionPreviewHasNoEllipsis() {
    let result = build([st("A", 0)], [["A", "just a few words"]])
    #expect(result[0].preview == "just a few words")
}

@Test func previewCutsAtWordBoundary() {
    let text = String(repeating: "abcdefghi ", count: 20)
    let result = build([st("A", 0)], [["A", Line(text)]])
    let p = result[0].preview
    #expect(p.hasSuffix("…"))
    #expect(p.dropLast().split(separator: " ").allSatisfy { $0 == "abcdefghi" })
}

@Test func wordCountAndSeconds() {
    let words = String(repeating: "w ", count: 155)
    let pages: [[Line]] = [["Chapter 1", Line(words)], [Line(words)]]
    let result = build([st("Chapter 1", 0)], pages)
    #expect(result[0].wordCount == 2 + 155 + 155)
    #expect(abs(result[0].estimatedSeconds - Double(312) / 155.0 * 60) < 0.0001)
}

@Test func unsortedDuplicateAndOutOfRangeStartsAreRepaired() {
    let pages: [[Line]] = [["Chapter 1", long, long], ["Chapter 2", long, long]]
    let doc = DocumentBuilder.document(pages: pages)
    let r = RangeBuilder.buildWithWarnings(
        starts: [st("Chapter 2", 1), st("Chapter 1", 0), st("Dup", 1), st("Beyond", 5)], document: doc)
    #expect(r.chapters.map(\.title) == ["Chapter 1", "Chapter 2"])
    #expect(r.warnings.count == 3)
}

@Test func detectorAppendsBuildWarningsAndKinds() {
    struct S: ChapterStrategy {
        func findStarts(in document: ExtractedDocument) -> StrategyResult? {
            StrategyResult(starts: [st("Dedication", 0), st("Chapter 1", 1), st("Chapter 1 again", 1)],
                           method: .tableOfContents, warnings: ["x"])
        }
    }
    let doc = DocumentBuilder.document(pages: [["Dedication", long, long], ["Chapter 1", long, long]])
    let result = ChapterDetector(strategies: [S()]).detect(doc)
    #expect(result.warnings.count == 2)
    #expect(result.chapters.map(\.kind) == [.front, .body])
}

// MARK: - Invariant

private struct LCG {
    var state: UInt64
    mutating func next(_ n: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(n))
    }
}

@Test func sectionsCoverEveryLineExactlyOnce() {
    let titles = ["Chapter 1", "Dedication", "Notes", "Prologue", "Index", "Chapter 2", "Credits", "The End"]
    for seed in 1...40 {
        var rng = LCG(state: UInt64(seed))
        let pageCount = 1 + rng.next(8)
        let pages: [[Line]] = (0..<pageCount).map { _ in
            (0..<rng.next(7)).map { _ in rng.next(3) == 0 ? long : Line("w\(rng.next(100)) x") }
        }
        let doc = DocumentBuilder.document(pages: pages)
        var starts: [ChapterStart] = []
        for _ in 0..<rng.next(7) {
            let p = rng.next(pageCount)
            let l = rng.next(max(1, pages[p].count))
            starts.append(st(titles[rng.next(titles.count)], p, l, heading: rng.next(3)))
        }
        let result = RangeBuilder.build(starts: starts, document: doc)
        #expect(!result.isEmpty)
        // Contiguous and ordered: each end is the next start; first start is the origin or has no lines before it.
        for (a, b) in zip(result, result.dropFirst()) {
            #expect(a.end == b.start, "seed \(seed)")
            #expect(a.start < a.end, "seed \(seed)")
        }
        #expect(result.last!.end == pos(pageCount))
        // Every line belongs to exactly one section.
        var counts: [TextPosition: Int] = [:]
        for c in result {
            for page in doc.pages {
                for line in page.lines {
                    let p = pos(line.pageIndex, line.lineIndex)
                    if p >= c.start && p < c.end { counts[p, default: 0] += 1 }
                }
            }
        }
        let total = doc.pages.reduce(0) { $0 + $1.lines.count }
        #expect(counts.count == total, "seed \(seed)")
        #expect(counts.values.allSatisfy { $0 == 1 }, "seed \(seed)")
        #expect(result.reduce(0) { $0 + $1.wordCount } == doc.pages.flatMap(\.lines).reduce(0) {
            $0 + $1.text.split(whereSeparator: \.isWhitespace).count }, "seed \(seed)")
    }
}

@Test func headingLinesAreClampedToSectionLineCount() {
    // One section of 3 lines, claimed heading of 50 lines; nothing to merge with, so it stays standalone.
    let pages: [[Line]] = [["Chapter 1", long, long]]
    let result = build([st("Chapter 1", 0, heading: 50)], pages)
    #expect(result.count == 1)
    #expect(result[0].headingLines == 3)
}
