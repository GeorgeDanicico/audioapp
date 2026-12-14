import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

struct ParagraphBuilderTests {
    /// PageBuilder's default column: left 72, width 288, body 11 pt, pitch 15.
    private let layout = BookLayout(bodyFontSize: 11, columnLeft: 72, columnWidth: 288, linePitch: 15)

    private func build(_ pages: [PageBuilder], layout: BookLayout? = nil) -> (paragraphs: [DraftParagraph], warnings: [String]) {
        let doc = DocumentBuilder.document(layoutPages: pages)
        var warnings: [String] = []
        let lines = doc.pages.flatMap(\.lines)
        return (ParagraphBuilder().build(lines: lines, layout: layout ?? self.layout, warnings: &warnings), warnings)
    }

    private func page(_ fill: (inout PageBuilder) -> Void) -> PageBuilder {
        var p = PageBuilder()
        fill(&p)
        return p
    }

    private func texts(_ paragraphs: [DraftParagraph]) -> [String] { paragraphs.map(\.text) }

    // MARK: - Each signal alone

    @Test func continuousLinesStayOneParagraph() {
        let (ps, warnings) = build([page { $0.paragraph(["One line", "two line", "three line."], top: 100) }])
        #expect(texts(ps) == ["One line two line three line."])
        #expect(warnings.isEmpty)
    }

    @Test func gapAloneBreaks() {
        // Full-width last line, no indent, but 1.6 x pitch of space.
        let (ps, _) = build([page { p in
            p.paragraph(["Alpha one", "alpha two"], top: 100)
            p.paragraph(["Beta one", "beta two"], top: 100 + 2 * 15 + 9)
        }])
        #expect(texts(ps) == ["Alpha one alpha two", "Beta one beta two"])
    }

    @Test func gapInsideASentenceDoesNotBreak() {
        // The Psychology of Money, "7. Freedom": a quote set with double spacing put "$20", "k" and "per year" on
        // three lines, which became three paragraphs ("... paying $20" / "k" / "per year"), read with pauses.
        let (ps, _) = build([page { p in
            p.line("I had a day job in midtown Manhattan paying $20", y: 100, width: 220)
            p.line("k", y: 132, width: 6)
            p.line("per year—about minimum wage ... I never ate out.", y: 164)
            p.line("My cost of living was about $1000/month.", y: 179, width: 200)
        }])
        #expect(texts(ps) == ["I had a day job in midtown Manhattan paying $20 k per year—about minimum wage ... "
                              + "I never ate out. My cost of living was about $1000/month."])
    }

    @Test func gapStillBreaksAfterPunctuationOrBeforeACapital() {
        // A line ending in a comma or a sentence end, or a next line starting with a capital, keeps the gap's break.
        let (ps, _) = build([page { p in
            p.paragraph(["Alpha one", "alpha two,"], top: 100)
            p.paragraph(["beta one", "beta two"], top: 100 + 2 * 15 + 9)
            p.paragraph(["Gamma one", "gamma two"], top: 100 + 4 * 15 + 18)
        }])
        #expect(texts(ps) == ["Alpha one alpha two,", "beta one beta two", "Gamma one gamma two"])
    }

    @Test func smallGapDoesNotBreak() {
        // 1.3 x pitch: under the 1.35 threshold.
        let (ps, _) = build([page { p in
            p.paragraph(["Alpha one", "alpha two"], top: 100)
            p.paragraph(["beta one", "beta two"], top: 100 + 15 + 19.5)
        }])
        #expect(ps.count == 1)
    }

    @Test func indentAloneBreaks() {
        // The first paragraph ends with a full-width line without punctuation; only the indent marks the break.
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "alpha two"], top: 100)
            p.paragraph(["Beta one", "beta two"], top: next, firstLineIndent: 18)
        }])
        #expect(texts(ps) == ["Alpha one alpha two", "Beta one beta two"])
    }

    @Test func tinyIndentIsNoise() {
        // 5 pt is under max(6, 0.6 x 11).
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "alpha two"], top: 100)
            p.paragraph(["beta one", "beta two"], top: next, firstLineIndent: 5)
        }])
        #expect(ps.count == 1)
    }

    @Test func shortLineEndingASentenceBreaks() {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "alpha ends."], top: 100, lastLineWidth: 120)
            p.paragraph(["Beta one", "beta two"], top: next)
        }])
        #expect(texts(ps) == ["Alpha one alpha ends.", "Beta one beta two"])
    }

    @Test(arguments: ["he said.\u{201D}", "she asked?\"", "the end.)", "and so…", "wait!’"])
    func shortLineEndingWithClosersBreaks(_ ending: String) {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", ending], top: 100, lastLineWidth: 120)
            p.paragraph(["Beta one"], top: next)
        }])
        #expect(ps.count == 2)
    }

    @Test func shortLineWithoutSentenceEndDoesNotBreak() {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "alpha continues,"], top: 100, lastLineWidth: 120)
            p.paragraph(["beta one"], top: next)
        }])
        #expect(ps.count == 1)
    }

    // MARK: - Full-width lines

    @Test func fullWidthLastLineFollowedByIndentBreaks() {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "the last line is full width."], top: 100)
            p.paragraph(["Beta one", "beta two."], top: next, firstLineIndent: 18, lastLineWidth: 100)
        }])
        #expect(texts(ps) == ["Alpha one the last line is full width.", "Beta one beta two."])
    }

    @Test func fullWidthLineEndingWithPeriodMidParagraphDoesNotBreak() {
        // Justified text: a sentence ends exactly at the line end, the paragraph goes on with no indent or gap.
        let (ps, _) = build([page { p in
            p.paragraph(["First line ends a sentence.", "Second line goes on", "and ends."], top: 100,
                        firstLineIndent: 18, lastLineWidth: 90)
        }])
        #expect(texts(ps) == ["First line ends a sentence. Second line goes on and ends."])
    }

    @Test func linesAreFilledInOrder() {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["The infor-", "mation was", "given."], top: 100, firstLineIndent: 18,
                                   lastLineWidth: 60)
            p.paragraph(["Next one."], top: next, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(ps.map(\.lines) == [["The infor-", "mation was", "given."], ["Next one."]])
        #expect(ps[0].text == "The infor- mation was given.")
        #expect(ps.allSatisfy { !$0.isHeading && !$0.startsAfterHeading })
    }

    // MARK: - Page breaks

    @Test func paragraphContinuesAcrossPages() {
        let one = page { $0.paragraph(["Alpha one", "alpha two"], top: 500, firstLineIndent: 18) }
        let two = page { $0.paragraph(["alpha three", "alpha four."], top: 60, lastLineWidth: 100) }
        let (ps, _) = build([one, two])
        #expect(ps.map(\.lines) == [["Alpha one", "alpha two", "alpha three", "alpha four."]])
    }

    @Test func fullWidthSentenceEndAtPageBottomContinues() {
        // The gap between pages is ignored; a full-width line ending in "." with an unindented next page continues.
        let one = page { $0.paragraph(["Alpha one", "alpha two ends."], top: 500) }
        let two = page { $0.paragraph(["Alpha three", "alpha four."], top: 60, lastLineWidth: 100) }
        #expect(build([one, two]).paragraphs.count == 1)
    }

    @Test func fullWidthSentenceEndOnShortPageBreaks() {
        // Page one stops far above the bottom of page two, so its paragraph ended there even with a full-width line.
        let one = page { $0.paragraph(["Alpha one", "alpha two ends."], top: 20) }
        let two = page { $0.paragraph(["Beta one", "beta two", "beta three", "beta four", "beta five", "beta six."],
                                      top: 60, lastLineWidth: 100) }
        #expect(texts(build([one, two]).paragraphs) == ["Alpha one alpha two ends.",
                                                       "Beta one beta two beta three beta four beta five beta six."])
    }

    @Test func indentedFirstLineOnNewPageBreaks() {
        let one = page { $0.paragraph(["Alpha one", "alpha two"], top: 500) }
        let two = page { $0.paragraph(["Beta one", "beta two."], top: 60, firstLineIndent: 18, lastLineWidth: 100) }
        let (ps, _) = build([one, two])
        #expect(texts(ps) == ["Alpha one alpha two", "Beta one beta two."])
    }

    @Test func shortSentenceEndAtPageBottomBreaks() {
        let one = page { $0.paragraph(["Alpha one", "alpha ends."], top: 500, lastLineWidth: 100) }
        let two = page { $0.paragraph(["Beta one", "beta two."], top: 60, lastLineWidth: 100) }
        #expect(build([one, two]).paragraphs.count == 2)
    }

    @Test func mirroredMarginsDoNotLookIndented() {
        // Right-hand pages have their column 18 pt further right; the measured column is the left pages'.
        let left = page { $0.paragraph(["Alpha one", "alpha two", "alpha three"], top: 400, firstLineIndent: 18) }
        let right = page { p in
            let next = p.paragraph(["alpha four", "alpha five", "alpha six."], top: 60, x: 90, lastLineWidth: 100)
            p.paragraph(["Beta one", "beta two", "beta three."], top: next, x: 90, firstLineIndent: 18,
                        lastLineWidth: 100)
        }
        let (ps, _) = build([left, right, left])
        #expect(ps.count == 3)
        #expect(ps[0].lines.count == 6)
        #expect(ps[1].text == "Beta one beta two beta three.")
    }

    // MARK: - Headings

    @Test func largeHeadingIsItsOwnParagraph() {
        let (ps, _) = build([page { p in
            p.heading("Chapter Two", y: 80, size: 18)
            let next = p.paragraph(["First body", "line ends."], top: 120, lastLineWidth: 100)
            p.paragraph(["Second body."], top: next, firstLineIndent: 18, lastLineWidth: 100)
        }])
        #expect(texts(ps) == ["Chapter Two", "First body line ends.", "Second body."])
        #expect(ps.map(\.isHeading) == [true, false, false])
        #expect(ps.map(\.startsAfterHeading) == [false, true, false])
    }

    @Test func wrappedHeadingLinesJoinAndDifferentSizesSplit() {
        let (ps, _) = build([page { p in
            p.line("CHAPTER 3", y: 60, size: 20, bold: true)
            p.line("On the Shortness", y: 90, width: 150, size: 16, bold: true)
            p.line("of Life", y: 110, width: 60, size: 16, bold: true)
            p.paragraph(["Body text."], top: 150, lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["CHAPTER 3", "On the Shortness of Life", "Body text."])
        #expect(ps.map(\.isHeading) == [true, true, false])
        #expect(ps[1].lines == ["On the Shortness", "of Life"])
        #expect(ps.map(\.startsAfterHeading) == [false, false, true])
    }

    @Test func boldShortLineStandingAloneIsAHeading() {
        let (ps, _) = build([page { p in
            let next = p.paragraph(["Alpha one", "alpha ends."], top: 100, lastLineWidth: 100)
            p.line("A Section", y: next + 15, width: 60, bold: true)
            p.paragraph(["Beta one", "beta ends."], top: next + 45, lastLineWidth: 100)
        }])
        #expect(texts(ps) == ["Alpha one alpha ends.", "A Section", "Beta one beta ends."])
        #expect(ps.map(\.isHeading) == [false, true, false])
        #expect(ps[2].startsAfterHeading)
    }

    @Test func boldLineInsideAParagraphIsNotAHeading() {
        // A short bold last line that the paragraph runs into (no gap, previous line not finished).
        let (ps, _) = build([page { p in
            p.paragraph(["Alpha one", "alpha two and"], top: 100, firstLineIndent: 18)
            p.line("remember this.", y: 130, width: 80, bold: true)
            p.paragraph(["Beta one."], top: 145, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(ps.map(\.isHeading) == [false, false])
        #expect(ps[0].text == "Alpha one alpha two and remember this.")
    }

    // MARK: - Centered lines and block quotes

    @Test func centeredEpigraphKeepsLineBreaks() {
        let (ps, _) = build([page { p in
            p.centered("Whatever happens at all", y: 100)
            p.centered("happens as it should", y: 115)
            p.centered("Thou wilt find this true", y: 130)
            p.centered("Marcus Aurelius", y: 145)
            p.paragraph(["Body starts here and", "runs on."], top: 175, lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["Whatever happens at all happens as it should", "Thou wilt find this true",
                              "Marcus Aurelius", "Body starts here and runs on."])
    }

    @Test func superscriptStretchingALineBoxIsNotAGap() {
        // A footnote marker ("ice.¹⁵") can make PDFKit report a line box reaching several points lower than its
        // neighbors (seen in The Psychology of Money). The tops are still one pitch apart: no paragraph break.
        var doc = DocumentBuilder.document(layoutPages: [page { p in
            p.paragraph(["It was agreed that Earth had, on", "multiple occasions, been covered in ice.¹⁵ There was",
                         "too much evidence."], top: 100, lastLineWidth: 100)
        }])
        let b = doc.pages[0].lines[1].bounds!
        doc.pages[0].lines[1].bounds = CGRect(x: b.minX, y: b.minY, width: b.width, height: b.height + 7)
        var warnings: [String] = []
        let ps = ParagraphBuilder().build(lines: doc.pages[0].lines, layout: layout, warnings: &warnings)
        #expect(ps.count == 1)
        // A real gap moves both edges and still breaks.
        let (gap, _) = build([page { p in
            p.paragraph(["Alpha one", "alpha two"], top: 100)
            p.paragraph(["Beta one", "beta two"], top: 100 + 2 * 15 + 9)
        }])
        #expect(gap.count == 2)
    }

    @Test func indentedVerseJoinsUntilASentenceEnds() {
        // A poem quoted flush at an indent (Courage Is Calling): short lines sharing one indented edge. Lines join
        // until one ends a sentence; the gap before the second stanza still breaks.
        let (ps, _) = build([page { p in
            p.paragraph(["He wrote of her in a poem,", "carrying a lamp."], top: 100, lastLineWidth: 90)
            p.line("On England’s annals, through the long", y: 145, x: 92, width: 170)
            p.line("Hereafter of her speech and song,", y: 160, x: 92, width: 150)
            p.line("That light its rays shall cast", y: 175, x: 92, width: 140)
            p.line("From portals of the past.", y: 190, x: 92, width: 120)
            p.line("A Lady with a Lamp shall stand", y: 225, x: 92, width: 140)
            p.line("In the great history of the land,", y: 240, x: 92, width: 150)
            p.line("Heroic womanhood.", y: 255, x: 92, width: 90)
            p.paragraph(["Heroic, period. Possible only because she", "was brave."], top: 285,
                        firstLineIndent: 18, lastLineWidth: 60)
        }])
        #expect(texts(ps) == ["He wrote of her in a poem, carrying a lamp.",
                              "On England’s annals, through the long Hereafter of her speech and song, That light its rays shall cast From portals of the past.",
                              "A Lady with a Lamp shall stand In the great history of the land, Heroic womanhood.",
                              "Heroic, period. Possible only because she was brave."])
    }

    @Test func indentedListOfBareItemsKeepsItsBreaks() {
        // Short indented lines with no punctuation at all are list items, not verse: one pause after each.
        let (ps, _) = build([page { p in
            p.paragraph(["The agenda had four items, set out", "as follows:"], top: 100, lastLineWidth: 90)
            p.line("Soviet interference in Poland", y: 130, x: 92, width: 140)
            p.line("The first meeting of the United Nations", y: 145, x: 92, width: 190)
            p.line("The first shipment of uranium", y: 160, x: 92, width: 140)
        }])
        #expect(texts(ps) == ["The agenda had four items, set out as follows:", "Soviet interference in Poland",
                              "The first meeting of the United Nations", "The first shipment of uranium"])
    }

    @Test func smallerSubheadingAboveAGapStillBreaks() {
        // A small bold run-in heading (smaller than body, so not a heading by size) followed by a gap: its box is
        // shorter, so top-to-top distance understates the gap; bottoms decide for lines of different sizes.
        let (ps, _) = build([page { p in
            p.paragraph(["The last line of the section."], top: 100, lastLineWidth: 150)
            p.line("COURAGE IS COURAGE", y: 135, width: 120, size: 8, bold: true)
            p.paragraph(["It has long been held that there are two kinds", "of courage."], top: 154, lastLineWidth: 60)
        }])
        #expect(ps.count == 3)
    }

    @Test func indentedOneLineSentencesStaySeparate() {
        // Rhetorical one-line paragraphs at the paragraph indent each end a sentence: not verse.
        let (ps, _) = build([page { p in
            p.line("Today, each of us receives our own call.", y: 100, x: 90, width: 200)
            p.line("To service.", y: 115, x: 90, width: 60)
            p.line("To take a risk.", y: 130, x: 90, width: 80)
        }])
        #expect(texts(ps) == ["Today, each of us receives our own call.", "To service.", "To take a risk."])
    }

    @Test func wideFirstLineRunsIntoItsCenteredLastLine() {
        // A centered two-line statement whose first line is nearly full width (so not itself centered).
        let (ps, _) = build([page { p in
            p.line("2. Low interest rates and the intentional birth of the", y: 100, x: 80, width: 272)
            p.centered("consumer.", y: 115)
            p.paragraph(["Body text starts here", "and runs on."], top: 145, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["2. Low interest rates and the intentional birth of the consumer.",
                              "Body text starts here and runs on."])
    }

    @Test func indentedLineContinuingASentenceIsAWrap() {
        // A bold statement set centered with both lines nearly full width: the second line sits further in than
        // the paragraph indent, but it continues the sentence in lowercase, so it is not a new paragraph.
        let (ps, _) = build([page { p in
            p.line("3. A barbelled personality, optimistic about the future, but paranoid", y: 100, x: 78, width: 280)
            p.line("about what will prevent you from getting there, is vital.", y: 115, x: 90, width: 256)
            p.paragraph(["Optimism is usually defined as a belief", "that things will go well."], top: 145, lastLineWidth: 120)
        }])
        #expect(texts(ps) == ["3. A barbelled personality, optimistic about the future, but paranoid about what will prevent you from getting there, is vital.",
                              "Optimism is usually defined as a belief that things will go well."])
    }

    @Test func narrowOpeningRunningOnIntoTheColumnIsNotAQuote() {
        // A chapter opening set in from both sides for two lines (it looks like a block quote) whose second line
        // runs on mid-sentence into the full-width text below: one paragraph.
        let (ps, _) = build([page { p in
            p.line("If courage is the act of putting your life on", y: 100, x: 100, width: 230)
            p.line("the line, then the heroic is very simple: It is", y: 115, x: 100, width: 230)
            p.paragraph(["risking oneself for someone else.", "It is more."], top: 130, lastLineWidth: 80)
        }])
        #expect(ps.count == 1)
    }

    @Test func linesBesideADropCapContinueTheParagraph() {
        // The first two lines of a chapter run beside a drop cap (already merged into line one), so both sit at a
        // deep indent; the second starts lowercase after a comma and continues the paragraph.
        let (ps, _) = build([page { p in
            p.line("The psychologist, after surviving the camps,", y: 100, x: 110, width: 250)
            p.line("spoke of his surprise with the vacuum that had", y: 115, x: 110, width: 250)
            p.paragraph(["fallen over Europe.", "Good had prevailed."], top: 130, lastLineWidth: 100)
        }])
        #expect(ps.count == 1)
    }

    @Test func epigraphEndingInACenteredLineIsNotAQuote() {
        // An epigraph whose last line is centered and whose attribution is set narrower: the centered line, far
        // right of the attribution's edge, is not a first-line indent of a block quote, so the epigraph's sentence
        // runs on into it.
        let (ps, _) = build([page { p in
            p.line("“I have been at this for 30 years. The simple math", y: 100, x: 76, width: 280)
            p.line("is, some projects work. No reason to belabor either", y: 115, x: 76, width: 280)
            p.line("one. Just get on to the next.”", y: 130, x: 162, width: 108)            // centered, narrow
            p.line("—An actor accepting an award, 2020", y: 160, x: 118, width: 196)   // centered, wider
            p.paragraph(["Body text starts here", "and runs on."], top: 190, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["“I have been at this for 30 years. The simple math is, some projects work. No reason to belabor either one. Just get on to the next.”",
                              "—An actor accepting an award, 2020", "Body text starts here and runs on."])
    }

    @Test func centeredLineFollowedDirectlyByBodyBreaks() {
        let (ps, _) = build([page { p in
            p.centered("* * *", y: 100)
            p.paragraph(["Body starts here", "and runs on."], top: 115, lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["* * *", "Body starts here and runs on."])
    }

    @Test func blockQuoteIsItsOwnParagraph() {
        let (ps, _) = build([page { p in
            let a = p.paragraph(["Alpha one", "alpha says that"], top: 100, firstLineIndent: 18)
            let b = p.paragraph(["the quoted text runs over", "several lines, set narrower", "on both sides."],
                                top: a, x: 100, width: 232, lastLineWidth: 100)
            p.paragraph(["and alpha goes on", "to the end."], top: b, lastLineWidth: 100)
        }])
        #expect(texts(ps) == ["Alpha one alpha says that",
                              "the quoted text runs over several lines, set narrower on both sides.",
                              "and alpha goes on to the end."])
    }

    @Test func blockQuoteBreaksInsideItsOwnMeasure() {
        // Two quoted paragraphs: the first ends short with a period; the second is indented within the quote.
        let (ps, _) = build([page { p in
            let a = p.paragraph(["Quote one runs", "and ends."], top: 100, x: 100, width: 232, lastLineWidth: 80)
            p.paragraph(["Quote two runs", "and ends."], top: a, x: 100, width: 232, firstLineIndent: 12,
                        lastLineWidth: 80)
        }])
        #expect(texts(ps) == ["Quote one runs and ends.", "Quote two runs and ends."])
    }

    @Test func indentedDialogueLinesAreSeparateParagraphs() {
        // One-line paragraphs, each indented: not a block quote, each its own paragraph.
        let (ps, _) = build([page { p in
            p.line("\u{201C}Yes,\u{201D} he said, \u{201C}I will go to the market.\u{201D}", y: 100, x: 90, width: 250)
            p.line("\u{201C}Then go.\u{201D}", y: 115, x: 90, width: 60)
            p.line("\u{201C}I will, tomorrow.\u{201D}", y: 130, x: 90, width: 100)
            p.paragraph(["He went the next day", "as he said."], top: 145, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(ps.count == 4)
        #expect(ps[3].text == "He went the next day as he said.")
    }

    @Test func dialogueRunningOverLinesJoins() {
        let (ps, _) = build([page { p in
            p.paragraph(["\u{201C}Come here,\u{201D} he said, \u{201C}and look at", "this.\u{201D}"], top: 100,
                        firstLineIndent: 18, lastLineWidth: 40)
            p.paragraph(["\u{201C}What is it?\u{201D}"], top: 130, firstLineIndent: 18, lastLineWidth: 80)
        }])
        #expect(ps.count == 2)
        #expect(ps[0].lines.count == 2)
    }

    // MARK: - No positions

    @Test func withoutBoundsFallsBackToPunctuationAndCapitals() {
        var doc = DocumentBuilder.document(layoutPages: [page { p in
            p.paragraph(["Alpha one ends.", "Beta starts", "and goes on.", "\u{201C}Quoted,\u{201D} said one.",
                         "Mr. Smith ended.", "lowercase goes on."], top: 100)
        }])
        for l in doc.pages[0].lines.indices { doc.pages[0].lines[l].bounds = nil }
        var warnings: [String] = []
        let ps = ParagraphBuilder().build(lines: doc.pages[0].lines, layout: layout, warnings: &warnings)
        #expect(texts(ps) == ["Alpha one ends.", "Beta starts and goes on.", "\u{201C}Quoted,\u{201D} said one.",
                              "Mr. Smith ended. lowercase goes on."])
        #expect(warnings.count == 1)
    }

    @Test func emptyInputGivesNothing() {
        var warnings: [String] = []
        #expect(ParagraphBuilder().build(lines: [], layout: layout, warnings: &warnings).isEmpty)
        #expect(warnings.isEmpty)
    }

    @Test func profiledLayoutGivesTheSameBreaks() {
        let pages = (0..<4).map { _ in page { p in
            var top = 80.0
            for _ in 0..<4 {
                top = p.paragraph(PageBuilder.filler(4), top: top, firstLineIndent: 18, lastLineWidth: 120)
            }
        } }
        let doc = DocumentBuilder.document(layoutPages: pages)
        let profiled = LayoutProfiler().profile(doc)
        var warnings: [String] = []
        let ps = ParagraphBuilder().build(lines: doc.pages.flatMap(\.lines), layout: profiled, warnings: &warnings)
        #expect(ps.count == 16)
        #expect(ps.allSatisfy { $0.lines.count == 4 })
    }

    // MARK: - Spike fixtures end to end

    /// The body lines of a fixture chapter, with page furniture and small-print footnotes dropped by a simple
    /// zone and size rule (the real filters are tested on their own).
    private func fixtureChapter(_ fixture: Fixture, _ title: String?) throws -> (lines: [LineRecord], layout: BookLayout) {
        let pdf = try #require(PDFDocument(url: fixture.url))
        let doc = LineExtractor().extract(pdf)
        let layout = LayoutProfiler().profile(doc)
        let result = ChapterDetector.default.detect(doc)
        let range = try #require(title == nil ? result.chapters.first : result.chapters.first { $0.title == title })
        var lines: [LineRecord] = []
        var n = 0
        for page in doc.pages {
            for line in page.lines {
                let pos = TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex)
                guard pos >= range.start, pos < range.end else { continue }
                n += 1
                if n <= range.headingLines { continue }
                if let b = line.bounds {
                    let mid = Double(b.midY)
                    if mid < layout.topZone * page.height || mid > (1 - layout.bottomZone) * page.height { continue }
                }
                if line.fontSize < 0.85 * layout.bodyFontSize { continue }
                lines.append(line)
            }
        }
        return (lines, layout)
    }

    private func paragraphs(_ fixture: Fixture, _ title: String?) throws -> [DraftParagraph] {
        let (lines, layout) = try fixtureChapter(fixture, title)
        var warnings: [String] = []
        let ps = ParagraphBuilder().build(lines: lines, layout: layout, warnings: &warnings)
        #expect(warnings.isEmpty)
        #expect(ps.flatMap(\.lines) == lines.map(\.text), "every line kept, in order")
        return ps
    }

    @Test func withOutlineBookOneHasSixParagraphs() throws {
        let ps = try paragraphs(.withOutline, "Book One")
        #expect(ps.count == 6)
        #expect(ps.map { $0.text.prefix(12) } == ["From my gran", "From my gove", "From Rusticu", "From Apollon",
                                                  "From Alexand", "From Fronto "])
        let endings = ["the rich.", "listen to slander.", "his own collection.", "hurried into oﬀence.",
                       "fit suggestion.", "affection."]
        for (p, end) in zip(ps, endings) { #expect(p.text.hasSuffix(end), "\(p.text)") }
        // The hyphenated line end is left for HyphenJoiner.
        #expect(ps[2].lines.contains("myself with infor-"))
        #expect(ps.allSatisfy { !$0.isHeading })
    }

    @Test func withOutlineBookTwoHasThreeParagraphs() throws {
        let ps = try paragraphs(.withOutline, "Book Two")
        #expect(ps.count == 3)
        #expect(ps.map(\.lines.count) == [3, 5, 3])
        #expect(ps[2].text.hasSuffix("to be vexed and to turn away."))
    }

    @Test func withOutlineIntroductionAndBookThree() throws {
        #expect(try paragraphs(.withOutline, "Introduction").map(\.lines.count) == [4, 4, 3])
        #expect(try paragraphs(.withOutline, "Book Three").map(\.lines.count) == [5, 5, 2, 6, 3])
    }

    @Test func noOutlineWholeBookHeadingsAndPageBreaks() throws {
        // One fixed chunk covers the whole book: headings stay in the lines and become heading paragraphs.
        let ps = try paragraphs(.noOutline, nil)
        let headings = ps.filter(\.isHeading).map(\.text)
        #expect(headings == ["MEDITATIONS", "Marcus Aurelius", "Introduction",
                             "CHAPTER 1", "What I Owe to Others", "CHAPTER 2", "The Morning Resolve",
                             "CHAPTER 3", "On the Shortness of Life", "CHAPTER 4", "The Ruling Faculty",
                             "CHAPTER 5", "Of the Common Nature", "Epilogue"])
        #expect(ps.filter { !$0.isHeading }.count == 21)
        // Each first paragraph after a heading is marked.
        let after = ps.filter(\.startsAfterHeading).map { String($0.text.prefix(20)) }
        #expect(after == ["The Emperor Marcus A", "From my grandfather ", "Begin the morning by", "We ought to consider",
                          "That which rules wit", "But I who have seen ", "Thus the thoughts of"])
        // Page 3 starts with an indented line: a new paragraph, not a continuation of page 2's last one.
        #expect(ps.contains { $0.text.hasPrefix("For we are made for co-operation") && $0.lines.count == 3 })
        // "self-" at a line end stays for HyphenJoiner, inside its paragraph.
        #expect(ps.contains { $0.lines.first == "He held that nothing is more self-" && $0.lines.count == 3 })
    }
}
