import Testing
import Foundation
@testable import AudiobookCore

private func pos(_ p: Int, _ l: Int = 0) -> TextPosition { TextPosition(pageIndex: p, lineIndex: l) }

@Suite struct TextCleanerPipelineTests {
    private let doc = DocumentBuilder.document(pages: [["CHAPTER 1", "The Start", "first line", "second line"], ["third line", "Chapter 2"]])

    @Test func titleComesFromHeadingLines() {
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(1, 1), headingLines: 2)
        let out = TextCleaner.clean(document: doc, range: r)
        #expect(out.title == "CHAPTER 1 The Start")
        #expect(out.text == "first line second line third line")
        #expect(out.chapterID == r.chapterID)
        #expect(out.stats.paragraphs == 1 && out.stats.sentences == 1)
    }

    @Test func imageHeadingUsesFallbackTitle() {
        // No heading lines (the heading is an image): the detected title is spoken.
        let r = ChapterRange(chapterID: UUID(), start: pos(0, 2), end: pos(1, 1), headingLines: 0)
        #expect(TextCleaner.clean(document: doc, range: r, fallbackTitle: "4. The Start").title == "4. The Start")
        #expect(TextCleaner.clean(document: doc, range: r).title == "")
    }

    @Test func damagedHeadingUsesFallbackTitle() {
        // Heading text as it comes out of a PDF whose "Th"/"fl" ligature glyphs are lost or whose capitals are split.
        let cases: [(heading: String, fallback: String)] = [
            ("e Call We Fear . . .", "The Call We Fear . . ."),
            ("Never Let em Intimidate You", "Never Let Them Intimidate You"),
            ("e Selessness of Love", "The Selflessness of Love"),
            ("e World W ants to Know", "The World Wants to Know"),
            ("Agency Is T aken, Not Given", "Agency Is Taken, Not Given"),
            ("PART I FEAR", "Part I: Fear"),          // same words: the detected title's case and colon win
        ]
        for c in cases {
            #expect(TextCleaner.chooseTitle(heading: c.heading, fallback: c.fallback) == c.fallback, "\(c.heading)")
        }
    }

    @Test func goodHeadingIsKept() {
        // The heading adds words to the bookmark: kept. No fallback: kept. "A" and "I" are words, not split capitals.
        #expect(TextCleaner.chooseTitle(heading: "Chapter 3 The Start", fallback: "The Start") == "Chapter 3 The Start")
        #expect(TextCleaner.chooseTitle(heading: "e Call", fallback: nil) == "e Call")
        #expect(TextCleaner.chooseTitle(heading: "A Lamp and I am Here", fallback: "A lamp") == "A Lamp and I am Here")
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(1, 1), headingLines: 2)
        #expect(TextCleaner.clean(document: doc, range: r, fallbackTitle: "The Start").title == "CHAPTER 1 The Start")
    }

    @Test func sentenceIndexStartsAtZero() {
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(1, 1), headingLines: 2)
        let out = TextCleaner.clean(document: doc, range: r)
        #expect(out.paragraphs.flatMap(\.sentences).map(\.index) == [0])
    }

    @Test func emptyRangeGivesNoParagraphs() {
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(0, 1), headingLines: 1)
        let out = TextCleaner.clean(document: doc, range: r)
        #expect(out.paragraphs.isEmpty && out.text.isEmpty)
    }

    @Test func isDeterministic() {
        let r = ChapterRange(chapterID: UUID(), start: pos(0), end: pos(1, 1), headingLines: 1)
        let layout = LayoutProfiler().profile(doc)
        #expect(TextCleaner.clean(document: doc, range: r, layout: layout)
                == TextCleaner.clean(document: doc, range: r, layout: layout))
        #expect(TextCleaner.clean(document: doc, range: r) == TextCleaner.clean(document: doc, range: r))
    }

    @Test func cleanedChapterRoundTrips() throws {
        var stats = CleanupStats(); stats.headersRemoved = 3; stats.hyphensJoined = 1
        let s = Sentence(index: 0, text: "Hello.", chunks: ["Hello."])
        let c = CleanedChapter(chapterID: UUID(), title: "T",
                               paragraphs: [CleanedParagraph(text: "Hello.", sentences: [s], isHeading: false, startsAfterHeading: true)],
                               stats: stats, warnings: ["w"])
        let back = try JSONDecoder().decode(CleanedChapter.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }

    @Test func bookLayoutRoundTripsAndProfilerUsesBodyFont() throws {
        let layout = LayoutProfiler().profile(doc)
        #expect(layout.bodyFontSize == doc.bodyFontSize && layout.pageCount == 2)
        let l = BookLayout(bodyFontSize: 11, columnLeft: 72, columnWidth: 400, linePitch: 14, runningHeadKeys: ["a b"], pageCount: 9)
        #expect(try JSONDecoder().decode(BookLayout.self, from: JSONEncoder().encode(l)) == l)
    }

    @Test func statsSummary() {
        var s = CleanupStats()
        #expect(s == CleanupStats())
        s.headersRemoved = 14; s.hyphensJoined = 9
        #expect(s.summary.hasPrefix("removed 14 headers, joined 9 hyphenations"))
    }
}

@Suite struct GluedInitialTests {
    /// Stub spell checker: these words exist.
    private let words: HyphenJoiner.WordCheck = { ["spent", "it", "is", "in", "after", "fter", "few", "again", "gain", "was", "mean"].contains($0.lowercased()) }

    @Test func spaceGoesBackOnlyWhenTheGluedWordIsNotAWord() {
        #expect(TextCleaner.separateGluedInitial("Ispent my college years.", isWord: words) == "I spent my college years.")
        #expect(TextCleaner.separateGluedInitial("Afew years ago.", isWord: words) == "A few years ago.")
        #expect(TextCleaner.separateGluedInitial("Iwas there.", isWord: words) == "I was there.")
        // Glued forms that are words stay: "It", "Is", "In", "After", "Again".
        for t in ["It was late.", "Is it late?", "In the end.", "After the war.", "Again and again."] {
            #expect(TextCleaner.separateGluedInitial(t, isWord: words) == t)
        }
        // Neither form a word (a name), capitals, other letters, already spaced: unchanged.
        for t in ["Ithaca is far.", "IBM grew.", "I spent it.", "Wspent", "A"] {
            #expect(TextCleaner.separateGluedInitial(t, isWord: words) == t)
        }
    }

    @Test func systemSpellCheckerSplitsIspent() {
        let doc = DocumentBuilder.document(pages: [["Ispent my college years working as a valet.", "It was fun."]])
        let r = ChapterRange(chapterID: UUID(), start: TextPosition(pageIndex: 0, lineIndex: 0),
                             end: TextPosition(pageIndex: 0, lineIndex: 2), headingLines: 0)
        #expect(TextCleaner.clean(document: doc, range: r, language: "en").text.hasPrefix("I spent my college years"))
    }
}
