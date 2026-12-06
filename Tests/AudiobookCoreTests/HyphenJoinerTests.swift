import Testing
import Foundation
@testable import AudiobookCore

@Suite struct HyphenJoinerTests {
    static let dict: Set<String> = ["information", "infor", "mation", "self", "evident", "anti", "american", "word", "the", "is", "a"]
    static let fake: HyphenJoiner.WordCheck = { dict.contains($0.lowercased()) }

    func run(_ lines: [String], joiner: HyphenJoiner = HyphenJoiner(isWord: fake)) -> (String, CleanupStats) {
        var s = CleanupStats()
        let out = joiner.join([DraftParagraph(text: "", lines: lines)], stats: &s)
        return (out[0].text, s)
    }

    @Test func joinsValidJoinedWord() {
        let (t, s) = run(["The infor-", "mation is here."])
        #expect(t == "The information is here.")
        #expect(s.hyphensJoined == 1 && s.hyphensKept == 0)
    }

    @Test func keepsHyphenWhenBothPartsAreWords() {
        let (t, s) = run(["It is self-", "evident."])
        #expect(t == "It is self-evident.")
        #expect(s.hyphensKept == 1 && s.hyphensJoined == 0)
    }

    @Test func unknownNameJoins() {
        #expect(run(["Parmu-", "larius came."]).0 == "Parmularius came.")
    }

    @Test func compoundPrefixUnknownKeeps() {
        #expect(run(["a self-", "xyzzy b"]).0 == "a self-xyzzy b")
    }

    @Test func pageEndSameAsLineEnd() {
        #expect(run(["end of page infor-", "mation start of next"]).0 == "end of page information start of next")
    }

    @Test func dashesUntouched() {
        var (t, s) = run(["word\u{2014}", "more"])
        #expect(t == "word\u{2014} more" && s.hyphensJoined == 0 && s.hyphensKept == 0)
        (t, s) = run(["word \u{2013}", "more"])
        #expect(t == "word \u{2013} more")
        (t, s) = run(["word -", "more"])
        #expect(t == "word - more")
    }

    @Test func uppercaseNextKeepsHyphenNoSpace() {
        let (t, s) = run(["an anti-", "American view"])
        #expect(t == "an anti-American view")
        #expect(s.hyphensKept == 1)
    }

    @Test func preservesTrailingPunctuationAndCase() {
        #expect(run(["Infor-", "mation, then"]).0 == "Information, then")
    }

    @Test func unicodeHyphenJoins() {
        #expect(run(["infor\u{2010}", "mation"]).0 == "information")
    }

    @Test func innerHyphensLeftAlone() {
        #expect(run(["a busy-body here", "and there"]).0 == "a busy-body here and there")
    }

    @Test func emptyLinesReturnsUnchanged() {
        var s = CleanupStats()
        let p = DraftParagraph(text: "keep infor- mation", lines: [], isHeading: true)
        #expect(HyphenJoiner(isWord: Self.fake).join([p], stats: &s) == [p])
    }

    @Test func cacheAvoidsRepeatChecks() {
        final class Counter: @unchecked Sendable { var n = 0 }
        let c = Counter()
        let j = HyphenJoiner(isWord: { w in c.n += 1; return Self.dict.contains(w) })
        _ = run(["infor-", "mation"], joiner: j)
        let after1 = c.n
        #expect(after1 > 0)
        let (t, s) = run(["infor-", "mation x", ], joiner: j)
        #expect(c.n == after1 && t == "information x" && s.hyphensJoined == 1)
    }

    @Test func realCheckerInformation() {
        #expect(run(["the infor-", "mation"], joiner: HyphenJoiner()).0 == "the information")
    }

    @Test func realCheckerSelfEvident() {
        #expect(run(["it is self-", "evident"], joiner: HyphenJoiner()).0 == "it is self-evident")
    }
}
