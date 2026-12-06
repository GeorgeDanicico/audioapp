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

    private func bodyPage(lines: Int = 20) -> PageBuilder {
        var page = PageBuilder()
        page.paragraph(PageBuilder.filler(lines), top: 80)
        return page
    }

    @Test func footnoteBlockRemoved() {
        var page = bodyPage()
        page.footnotes(["1 First note.", "continues here.", "2 Second note."])
        let r = run([page]).result
        #expect(r.lines.count == 20)
        #expect(r.removed.count == 3)
        #expect(r.removed.allSatisfy { $0.reason == .footnote })
        #expect(r.removed.map(\.text) == ["1 First note.", "continues here.", "2 Second note."])
    }

    @Test func blockContinuingOntoNextPage() {
        var p1 = bodyPage()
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
        ]
        var page = PageBuilder()
        page.paragraph(cases.map(\.0) + PageBuilder.filler(12), top: 80)
        let r = run([page])
        for (i, c) in cases.enumerated() { #expect(r.result.lines[i].text == c.1) }
        #expect(r.markers == 6)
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
        var page = bodyPage()
        page.footnotes(["1 Note."])
        let doc = DocumentBuilder.document(layoutPages: [page])
        let layout = LayoutProfiler().profile(doc)
        let r = FootnoteFilter().filter(lines: doc.pages.flatMap(\.lines), document: doc, layout: layout)
        #expect(r.removed.count == 1)
    }
}
