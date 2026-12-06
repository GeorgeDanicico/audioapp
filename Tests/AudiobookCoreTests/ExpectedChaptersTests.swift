import Testing
import Foundation
@testable import AudiobookCore

@Suite struct ExpectedChaptersTests {
    private func pos(_ p: Int, _ l: Int) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }

    private func chapter(_ title: String, _ p: Int, _ l: Int, kind: ChapterKind = .body, heading: Int = 1) -> DetectedChapter {
        DetectedChapter(title: title, kind: kind, start: pos(p, l), end: pos(p + 1, 0), headingLines: heading, match: .exact)
    }

    private func entry(_ title: String, _ p: Int, _ l: Int, kind: ChapterKind = .body, heading: Int? = 1) -> ExpectedBook.Entry {
        .init(title: title, kind: kind, start: pos(p, l), headingLines: heading)
    }

    private func result(_ chapters: [DetectedChapter], toc: [Int] = [], offset: Int? = nil) -> DetectionResult {
        DetectionResult(chapters: chapters, method: .tableOfContents, tocPages: toc, pageOffset: offset)
    }

    @Test func identicalListPasses() {
        let exp = ExpectedBook(sections: [entry("Intro", 1, 0), entry("One", 2, 3)])
        let cmp = ChapterComparison.compare(expected: exp, actual: result([chapter("Intro", 1, 0), chapter("One", 2, 3)]))
        #expect(cmp.passed && cmp.known.isEmpty)
    }

    @Test func trivialPunctuationAndCaseDoNotFail() {
        let exp = ExpectedBook(sections: [entry("Chapter 1: What I Owe to Others", 1, 0)])
        let cmp = ChapterComparison.compare(expected: exp, actual: result([chapter("what i owe to others!", 1, 0)]))
        #expect(cmp.passed)
    }

    @Test func missingExtraMovedKindHeading() {
        let exp = ExpectedBook(sections: [entry("A", 1, 0), entry("B", 2, 0), entry("C", 3, 0), entry("D", 4, 0, kind: .back)])
        let act = result([chapter("A", 1, 0), chapter("C", 3, 5), chapter("D", 4, 0, kind: .body), chapter("Z", 5, 0)])
        let cmp = ChapterComparison.compare(expected: exp, actual: act)
        #expect(!cmp.passed)
        #expect(cmp.failures.contains(.missing(title: "B", expectedStart: pos(2, 0))))
        #expect(cmp.failures.contains(.extra(title: "Z", start: pos(5, 0))))
        #expect(cmp.failures.contains(.moved(title: "C", expected: pos(3, 0), actual: pos(3, 5))))
        #expect(cmp.failures.contains(.kind(title: "D", expected: .back, actual: .body)))
        let heading = ChapterComparison.compare(expected: ExpectedBook(sections: [entry("A", 1, 0, heading: 2)]),
                                                actual: result([chapter("A", 1, 0, heading: 1)]))
        #expect(heading.failures == [.headingLines(title: "A", expected: 2, actual: 1)])
    }

    @Test func outOfOrderIsReported() {
        let exp = ExpectedBook(sections: [entry("A", 1, 0), entry("B", 2, 0)])
        let act = result([chapter("B", 2, 0), chapter("A", 1, 0)])
        let cmp = ChapterComparison.compare(expected: exp, actual: act)
        #expect(cmp.failures == [.order(title: "B")])
    }

    @Test func tocPagesAndOffsetAreCheckedOnlyWhenExpected() {
        let ok = ChapterComparison.compare(expected: ExpectedBook(sections: []), actual: result([], toc: [3], offset: 4))
        #expect(ok.passed)
        let bad = ChapterComparison.compare(expected: ExpectedBook(sections: [], tocPages: [2], pageOffset: 5),
                                            actual: result([], toc: [3], offset: nil))
        #expect(bad.failures == [.tocPages(expected: [2], actual: [3]), .pageOffset(expected: 5, actual: nil)])
    }

    @Test func knownIssuesDemoteMatchingDiffsOnly() {
        let exp = ExpectedBook(sections: [entry("A", 1, 0), entry("B", 2, 0), entry("C", 3, 0)],
                               knownIssues: ["B", "c: heading is split across a page break"])
        let act = result([chapter("A", 1, 1), chapter("C", 3, 9)])
        let cmp = ChapterComparison.compare(expected: exp, actual: act)
        #expect(cmp.failures == [.moved(title: "A", expected: pos(1, 0), actual: pos(1, 1))])
        #expect(cmp.known.count == 2)
        #expect(cmp.known.contains(.missing(title: "B", expectedStart: pos(2, 0))))
        #expect(cmp.known.contains(.moved(title: "C", expected: pos(3, 0), actual: pos(3, 9))))
        #expect(!cmp.passed)
        let allKnown = ChapterComparison.compare(expected: ExpectedBook(sections: [entry("A", 1, 0)], tocPages: [1], knownIssues: ["tocPages"]),
                                                 actual: result([chapter("A", 1, 0)], toc: [2]))
        #expect(allKnown.passed && allKnown.known.count == 1)
    }

    @Test func draftRoundTripsAndFixtureJSONDecodes() throws {
        let r = result([chapter("Intro", 6, 1)], toc: [3], offset: 5)
        let draft = ExpectedBook(draftFrom: r)
        #expect(draft.sections.first?.printedPage == 1)
        let data = Data(try draft.draftJSON().utf8)
        #expect(try JSONDecoder().decode(ExpectedBook.self, from: data) == draft)
        #expect(ChapterComparison.compare(expected: draft, actual: r).passed)

        let url = try #require(Fixture.tocOffset.expectedJSONURL)
        let fixture = try ExpectedBook.load(url)
        #expect(fixture.sections.count == 10 && fixture.tocPages == [3, 4] && fixture.pageOffset == 5)
    }

    @Test func knownIssueTitleMustMatchExactlyNotByPrefix() {
        let exp = ExpectedBook(sections: [entry("Money", 1, 0)], knownIssues: ["Money Matters"])
        let cmp = ChapterComparison.compare(expected: exp, actual: result([chapter("Money", 1, 4)]))
        #expect(cmp.failures.count == 1 && cmp.known.isEmpty)
    }

    @Test func knownIssueKeepsLabelsInTitlePart() {
        let exp = ExpectedBook(sections: [entry("Part Two", 1, 0), entry("Chapter 3", 2, 0), entry("Chapter 4", 3, 0)],
                               knownIssues: ["part two: split heading", "Chapter 3: reason"])
        let act = result([chapter("Part Two", 1, 1), chapter("Chapter 3", 2, 1), chapter("Chapter 4", 3, 1)])
        let cmp = ChapterComparison.compare(expected: exp, actual: act)
        #expect(cmp.known.count == 2)
        #expect(cmp.failures == [.moved(title: "Chapter 4", expected: pos(3, 0), actual: pos(3, 1))])
    }

    @Test func orderIssueCoversAllOrDiffsByTitle() {
        let exp = ExpectedBook(sections: [entry("A", 1, 0), entry("B", 2, 0)])
        let act = result([chapter("B", 2, 0), chapter("A", 1, 0)])
        var all = exp; all.knownIssues = ["order"]
        let c1 = ChapterComparison.compare(expected: all, actual: act)
        #expect(c1.passed && c1.known == [.order(title: "B")])
        var byTitle = exp; byTitle.knownIssues = ["B: swapped"]
        #expect(ChapterComparison.compare(expected: byTitle, actual: act).passed)
        var other = exp; other.knownIssues = ["A"]
        #expect(!ChapterComparison.compare(expected: other, actual: act).passed)
    }
}
