import Testing
import Foundation
@testable import AudiobookCore

@Suite struct FootnoteFilterTests {
    private func run(_ pages: [PageBuilder], isBodyChapter: Bool = true)
        -> (result: LineFilterResult, markers: Int, doc: ExtractedDocument) {
        let doc = DocumentBuilder.document(layoutPages: pages)
        let layout = LayoutProfiler().profile(doc)
        let lines = doc.pages.flatMap(\.lines)
        let out = FootnoteFilter().filterWithCount(lines: lines, document: doc, layout: layout,
                                                   isBodyChapter: isBodyChapter)
        return (out.result, out.markersRemoved, doc)
    }

    /// A word ending in `marker` is added to the first body line.
    private func bodyPage(lines: Int = 20, marker: String = "") -> PageBuilder {
        var page = PageBuilder()
        var text = PageBuilder.filler(lines)
        if !marker.isEmpty { text[0] += " end" + marker }
        page.paragraph(text, top: 80)
        return page
    }

    @Test func footnoteBlockRemoved() {
        var page = bodyPage(marker: "\u{00B9}")
        page.footnotes(["1 First note.", "continues here.", "2 Second note."])
        let r = run([page]).result
        #expect(r.lines.count == 20)
        #expect(r.removed.count == 3)
        #expect(r.removed.allSatisfy { $0.reason == .footnote })
        #expect(r.removed.map(\.text) == ["1 First note.", "continues here.", "2 Second note."])
    }

    @Test func blockContinuingOntoNextPage() {
        var p1 = bodyPage(marker: "\u{00B9}")
        p1.footnotes(["1 A long note that", "runs on."])
        var p2 = PageBuilder()
        p2.paragraph(PageBuilder.filler(20), top: 80)
        p2.footnotes(["and ends here on page two."])
        let r = run([p1, p2]).result
        #expect(r.lines.count == 40)
        #expect(r.removed.count == 3)
        #expect(Set(r.removed.map(\.position.pageIndex)) == [0, 1])
    }

    @Test func smallPrintPageKept() {
        var small = PageBuilder()
        small.paragraph(["Copyright 2020", "All rights reserved.", "ISBN 123"], top: 300, size: 7.5)
        small.paragraph(["Printed in the USA"], top: 500, size: 7.5)
        let r = run([bodyPage(), bodyPage(), small]).result
        #expect(r.lines.count == 44)
        #expect(r.removed.isEmpty)
    }

    @Test func smallPrintPageWithHeadingKept() {
        var small = PageBuilder()
        small.heading("Copyright", y: 100)
        small.paragraph(["All rights reserved.", "ISBN 123", "Printed in the USA"], top: 150, size: 7.5)
        let r = run([bodyPage(), bodyPage(), small]).result
        #expect(r.removed.isEmpty)
    }

    @Test func smallCaptionMidPageKept() {
        var page = PageBuilder()
        page.paragraph(PageBuilder.filler(10), top: 80)
        page.line("Figure 1. A small caption", y: 240, size: 7.5)
        let r = run([bodyPage(), page]).result
        #expect(r.removed.isEmpty)
        #expect(r.lines.count == 31)
    }

    @Test func smallTextFollowedByBodyKept() {
        var page = bodyPage(lines: 10)
        page.line("Small aside in lower part", y: 450, size: 7.5)
        page.paragraph(["More body text."], top: 480)
        let r = run([bodyPage(), page]).result
        #expect(r.removed.isEmpty)
    }

    @Test(arguments: [
        ["a small letter closing the page."],
        ["Name      Size    Speed", "Disk      500 GB  slow", "Memory    16 GB   fast"],
        ["An unnumbered small line"],
        ["1. Open the file.", "2. Read it.", "3) Close it."],
        ["1.5 GB of memory", "1999 was the year"],
        ["1st place goes to the cache", "1th."],
    ])
    func smallTextWithoutEvidenceKept(small: [String]) {
        var page = bodyPage(marker: small[0].hasPrefix("1.5") || small[0].hasPrefix("1st") ? "\u{00B9}" : "")
        page.footnotes(small)
        let r = run([page]).result
        #expect(r.removed.isEmpty)
        #expect(r.lines.count == 20 + small.count)
    }

    @Test func captionBeforeNoteKept() {
        var page = bodyPage(marker: "\u{00B9}")
        page.footnotes(["Figure 1. A small caption", "1 The note.", "its second line."])
        let r = run([page]).result
        #expect(r.removed.map(\.text) == ["1 The note.", "its second line."])
        #expect(r.lines.last?.text == "Figure 1. A small caption")
    }

    @Test(arguments: ["*", "\u{2020}", "\u{2021}", "\u{00A7}"])
    func symbolNoteRemoved(symbol: String) {
        var page = bodyPage(marker: symbol)
        page.footnotes(["\(symbol) See the appendix."])
        #expect(run([page]).result.removed.count == 1)
    }

    @Test(arguments: ["word*", "word*,", "(word)*", "1990*", "end.*)"])
    func symbolMarkerFound(body: String) {
        var page = bodyPage(marker: " " + body)
        page.footnotes(["* See the appendix."])
        #expect(run([page]).result.removed.count == 1)
    }

    @Test(arguments: ["\u{2022} item", "* item", "char *ptr", "a*b", "files /* here", "there */ now", "x*/", "word\u{2020}"])
    func symbolThatIsNotAMarkerKeepsTail(body: String) {
        var page = bodyPage(marker: " " + body)
        page.footnotes(["* See the appendix."])
        #expect(run([page]).result.removed.isEmpty)
    }

    @Test(arguments: ["sum();/*", "{/*", "}/*", "f(/*", "x)/*", "a,/*"])
    func commentAfterCodeIsNoNote(opener: String) {
        var page = bodyPage(marker: "*")
        page.footnotes(["\(opener) adds", "* the values", "*/"])
        #expect(run([page]).result.removed.isEmpty)
    }

    @Test func unclosedCommentKeepsLaterNotes() {
        var first = bodyPage()
        first.paragraph(["A comment opens with /* in C."], top: 500)
        var second = bodyPage(marker: "*")
        second.footnotes(["* A real note."])
        #expect(run([first, second]).result.removed.map(\.text) == ["* A real note."])
    }

    @Test func starLineInsideCommentIsNoNote() {
        var page = bodyPage(marker: "*")
        page.footnotes(["/* adds", "* the values", "*/"])
        #expect(run([page]).result.removed.isEmpty)
        // After the comment closes, a note is a note again.
        var after = bodyPage(marker: "*")
        after.footnotes(["/* adds", "* the values */", "* The note."])
        #expect(run([after]).result.removed.map(\.text) == ["* The note."])
    }

    @Test(arguments: [(".7", "7 A note."), ("\u{2077}", "7. A note."), ("\u{2077}", "\u{2077}A note."),
                      ("\u{2077}", "7) A note."),
                      ("\u{00B9}", "1https://example.com/a"), ("\u{00B9}", "1www.example.com"),
                      ("\u{00B9}", "1ibid., p. 4"), ("\u{00B9}", "1thesis, p. 4")])
    func numberedNoteRemoved(marker: String, note: String) {
        var page = bodyPage(marker: marker)
        page.footnotes([note])
        #expect(run([page]).result.removed.map(\.text) == [note])
    }

    @Test func noteMatchingIngestMarkerRemoved() {
        var page = bodyPage()
        page.footnotes(["4 A note."])
        let doc = DocumentBuilder.document(layoutPages: [page])
        var lines = doc.pages[0].lines
        lines[0].removedFootnoteMarkers = ["4"]
        let out = FootnoteFilter().filterWithCount(lines: lines, document: doc,
                                                   layout: LayoutProfiler().profile(doc))
        #expect(out.result.removed.map(\.text) == ["4 A note."])
    }

    @Test func lowercaseTailWithoutPreviousNotesKept() {
        var p2 = bodyPage()
        p2.footnotes(["and this is not a note."])
        #expect(run([bodyPage(), p2]).result.removed.isEmpty)
    }

    @Test func unitPowersStayAndAreNotMarkers() {
        let units = ["m", "cm", "mm", "km", "ft", "mi", "mc"].map { "5 \($0)\u{00B2} and \($0)\u{00B3}" }
        var page = PageBuilder()
        page.paragraph(units + ["5m\u{00B2}"] + PageBuilder.filler(12), top: 80)
        page.footnotes(["2 small items", "3 more items"])
        let r = run([page])
        #expect(r.result.lines.prefix(8).map(\.text) == units + ["5m\u{00B2}"])
        #expect(r.result.removed.isEmpty)
        #expect(r.markers == 0)
    }

    @Test func superscriptRemoval() {
        let cases: [(String, String)] = [
            ("Epictetus\u{00B9} said so.", "Epictetus said so."),
            ("end of sentence.\u{00B2}", "end of sentence."),
            ("word\u{00B9}\u{00B2} more", "word more"),
            ("x\u{2074}\u{2075}", "x"),
            ("a\u{2070} b\u{2079}", "a b"),
            ("\u{00B3} leading stays", "\u{00B3} leading stays"),
            ("5 \u{00B2} after space stays", "5 \u{00B2} after space stays"),
            ("3\u{00B2} digit base stays", "3\u{00B2} digit base stays"),
            ("1024\u{00B2} and 10\u{2076} stay", "1024\u{00B2} and 10\u{2076} stay"),
        ]
        var page = PageBuilder()
        page.paragraph(cases.map(\.0) + PageBuilder.filler(12), top: 80)
        let r = run([page])
        for (i, c) in cases.enumerated() { #expect(r.result.lines[i].text == c.1) }
        #expect(r.markers == 6)
    }

    @Test(arguments: [
        ("in 1984\u{00B2} and", "in 1984 and"), ("in 1984.\u{00B2} Then", "in 1984. Then"),
        ("(1984)\u{00B2} then", "(1984) then"), ("1984\u{00B2}", "1984"),
    ])
    func superscriptAfterYearIsAMarker(body: String, expected: String) {
        var page = PageBuilder()
        page.paragraph([body] + PageBuilder.filler(12), top: 80)
        page.footnotes(["2 A note."])
        let r = run([page])
        #expect(r.result.lines[0].text == expected)
        #expect(r.markers == 1)
        #expect(r.result.removed.map(\.text) == ["2 A note."])
    }

    @Test func powerIsNoMarker() {
        var page = bodyPage(marker: " 1024\u{00B2}")
        page.footnotes(["2 small items"])
        #expect(run([page]).result.removed.isEmpty)
    }

    @Test func ingestMarkersCounted() {
        var page = PageBuilder()
        page.paragraph(PageBuilder.filler(20), top: 80)
        var doc = DocumentBuilder.document(layoutPages: [page])
        var lines = doc.pages[0].lines
        lines[0].removedFootnoteMarkers = ["1"]
        lines[1].removedFootnoteMarkers = ["2", "3"]
        lines[2].text = "Word\u{00B9}"
        doc = DocumentBuilder.document(layoutPages: [page])
        let layout = LayoutProfiler().profile(doc)
        let out = FootnoteFilter().filterWithCount(lines: lines, document: doc, layout: layout)
        #expect(out.markersRemoved == 4)
        #expect(out.result.lines[2].text == "Word")
    }

    @Test func plainDigitsKeptWithOneWarning() {
        var page = PageBuilder()
        page.paragraph(["He said so.12", "Again it was.7 Later.", "Total of 12 items."] + PageBuilder.filler(17), top: 80)
        let r = run([page])
        #expect(r.result.lines[0].text == "He said so.12")
        #expect(r.result.warnings.count == 1)
        #expect(r.markers == 0)
    }

    @Test func noWarningWithoutPlainDigits() {
        let r = run([bodyPage()]).result
        #expect(r.warnings.isEmpty)
    }

    @Test func notBodyChapterReturnsUnchanged() {
        var page = bodyPage()
        page.footnotes(["1 Note."])
        let r = run([page], isBodyChapter: false)
        #expect(r.result.lines.count == 21)
        #expect(r.result.removed.isEmpty)
        #expect(r.markers == 0)
    }

    @Test func filterMatchesFilterWithCount() {
        var page = bodyPage(marker: "\u{00B9}")
        page.footnotes(["1 Note."])
        let doc = DocumentBuilder.document(layoutPages: [page])
        let layout = LayoutProfiler().profile(doc)
        let r = FootnoteFilter().filter(lines: doc.pages.flatMap(\.lines), document: doc, layout: layout)
        #expect(r.removed.count == 1)
    }
}
