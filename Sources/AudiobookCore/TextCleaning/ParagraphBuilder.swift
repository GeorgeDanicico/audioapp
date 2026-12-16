import Foundation
import CoreGraphics

/// Step 4: lines to paragraphs.
///
/// Paragraph breaks decide where the narrator pauses, so this step errs towards the signals a typesetter leaves:
/// extra vertical space, a first-line indent, a short line that ends a sentence, a heading. Every threshold is
/// measured against `BookLayout` (body size, column, pitch). See docs/MILESTONE-1.3-PLAN.md, task 7.
///
/// Each line is first given a role:
/// - **heading**: font at least `headingSizeFactor` x body (not part of a long run of such lines), or bold,
///   short and standing alone. Headings become their own paragraphs (`isHeading`); consecutive heading lines of
///   the same style that do not end a sentence are joined (a title wrapped over two lines).
/// - **block quote**: two or more consecutive lines sharing one left edge inset from the column, with the right
///   edge inset too (the first line may carry a paragraph indent, not more). Paragraph rules then apply inside the
///   quote's own measure.
/// - **centered**: both margins clearly inset and roughly equal (epigraphs, verse, scene breaks). Each centered
///   line is its own paragraph unless it clearly wraps mid-sentence (no punctuation at its end and the next
///   centered line starts lowercase); the same test joins a body line into a centered line that ends its text.
/// - **verse at an indent**: a run of short lines sharing one indented left edge, some ending in a comma or other
///   soft punctuation, is joined while a line does not end a sentence (otherwise each would be a one-line indented
///   paragraph); gaps still separate stanzas. A run of bare items without punctuation is a list and keeps its breaks.
/// - **body**: everything else, measured against the page's text column.
///
/// Between two lines of the same role a new paragraph starts when the vertical gap is over `gapFactor` x pitch
/// (same page only, and not where the text runs on mid-sentence: no punctuation, then a lowercase start), the line is indented by more than max(`indentMinimum`, `indentFontFactor` x font size), or
/// the previous line is short (its right edge before `shortLineFactor` of the measure) and ends a sentence.
/// Without line positions, a line ending a sentence followed by one starting with a capital or an opening quote
/// starts a new paragraph, and one warning is added.
public struct ParagraphBuilder: Sendable {
    /// A same-page gap (bottom to bottom) over this times the line pitch starts a paragraph.
    public static let gapFactor = 1.35
    /// Indents up to max(indentMinimum, indentFontFactor x font size) points are noise, not a paragraph start.
    public static let indentMinimum = 6.0
    public static let indentFontFactor = 0.6
    /// A line whose right edge stops before this fraction of the measure is short.
    public static let shortLineFactor = 0.85
    /// A line at least this times the body size is a heading (unless part of a long run of such lines).
    public static let headingSizeFactor = 1.15
    /// More than this many consecutive larger lines of one size are body text set large, not a heading.
    public static let maxHeadingRun = 4
    /// A bold line narrower than this fraction of the column can be a heading.
    public static let boldHeadingMaxWidth = 0.7
    /// Without positions, a bold line up to this many characters can be a heading.
    public static let boldHeadingMaxCharacters = 70
    /// Centered lines: each margin at least this fraction of the column...
    public static let centeredMinInset = 0.1
    /// ...and the two margins differ by at most max(indent threshold, this fraction of the column).
    public static let centeredSymmetry = 0.05
    /// Block quotes: the first line may be indented further than the rest by at most this many indent thresholds
    /// (a paragraph indent inside the quote); deeper, it is a centered line above a wider one (an epigraph).
    public static let quoteFirstLineIndents = 3.0
    /// Block quotes: the quote is at least this fraction of the column wide.
    public static let quoteMinWidth = 0.5
    /// A page whose last line ends more than this many line pitches above the lowest page bottom is not full.
    public static let shortPageLines = 2.0
    /// Two left edges within this many points are the same edge.
    public static let edgeTolerance = 1.5

    public init() {}

    public func build(lines: [LineRecord], layout: BookLayout, warnings: inout [String]) -> [DraftParagraph] {
        var items = lines.compactMap(Item.init)
        guard !items.isEmpty else { return [] }
        let m = Metrics(items: items, layout: layout)

        let missing = items.filter { $0.rect == nil }.count
        if missing > 0 || !m.hasColumn {
            let n = m.hasColumn ? missing : items.count
            warnings.append("Paragraphs: \(n) of \(items.count) lines have no position; paragraph breaks are "
                            + "guessed from sentence ends and capital letters.")
        }

        let pageLeft = pageLefts(items, m)
        for i in items.indices {
            items[i].pageLeft = pageLeft[items[i].page] ?? m.columnLeft
            items[i].regionLeft = items[i].pageLeft
            items[i].regionWidth = m.columnWidth
        }
        markHeadings(&items, m)
        if m.hasColumn {
            markQuotes(&items, m)
            markCentered(&items, m)
            markVerse(&items, m)
        }

        var result: [DraftParagraph] = []
        var current: [String] = []
        var currentIsHeading = false
        func flush() {
            guard !current.isEmpty else { return }
            let afterHeading = !currentIsHeading && (result.last?.isHeading ?? false)
            result.append(DraftParagraph(text: current.joined(separator: " "), lines: current,
                                         isHeading: currentIsHeading, startsAfterHeading: afterHeading))
            current = []
        }
        for i in items.indices {
            if i == 0 || startsParagraph(items[i - 1], items[i], m) {
                flush()
                currentIsHeading = items[i].isHeading
            }
            current.append(items[i].text)
        }
        flush()
        return result
    }

    // MARK: - Line model

    enum Role: Equatable { case body, quote(Int), centered }

    struct Item {
        let text: String
        let page: Int
        let fontSize: Double
        let isBold: Bool
        let rect: CGRect?
        var isHeading = false
        var role = Role.body
        /// Run id of verse set at an indent (see `markVerse`), nil for other lines.
        var verseRun: Int?
        /// Left edge and width of the measure the line sits in (column, quote or the centered line itself).
        var regionLeft = 0.0
        var regionWidth = 0.0
        /// The text column's left edge on the line's page.
        var pageLeft = 0.0

        init?(_ line: LineRecord) {
            let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            text = t; page = line.pageIndex; fontSize = line.fontSize; isBold = line.isBold
            if let b = line.bounds, b.width > 0, b.height > 0 { rect = b } else { rect = nil }
        }

        var minX: Double { Double(rect?.minX ?? 0) }
        var minY: Double { Double(rect?.minY ?? 0) }
        var maxX: Double { Double(rect?.maxX ?? 0) }
        var maxY: Double { Double(rect?.maxY ?? 0) }
        var width: Double { Double(rect?.width ?? 0) }
    }

    struct Metrics {
        let body: Double
        let pitch: Double
        let columnLeft: Double
        let columnWidth: Double
        /// False when there is no usable column (no positions at all): only text rules apply.
        let hasColumn: Bool
        /// The lowest bottom edge of any line in the input (the bottom of a full page), 0 without positions.
        let fullPageBottom: Double

        init(items: [Item], layout: BookLayout) {
            fullPageBottom = items.filter { $0.rect != nil }.map { $0.maxY }.max() ?? 0
            let sizes = items.map(\.fontSize).filter { $0 > 0 }.sorted()
            let body = layout.bodyFontSize > 0 ? layout.bodyFontSize : (sizes.isEmpty ? 12 : sizes[sizes.count / 2])
            self.body = body
            pitch = layout.linePitch > 0 ? layout.linePitch : 1.2 * body
            let placed = items.filter { $0.rect != nil }
            if layout.columnWidth > 0 {
                columnLeft = layout.columnLeft; columnWidth = layout.columnWidth
            } else if !placed.isEmpty {
                let lefts = placed.map(\.minX).sorted(), widths = placed.map(\.width).sorted()
                columnLeft = lefts[lefts.count / 2]
                columnWidth = widths[min(widths.count - 1, Int(Double(widths.count) * 0.9))]
            } else {
                columnLeft = 0; columnWidth = 0
            }
            hasColumn = columnWidth > 0 && !placed.isEmpty
        }

        func indentThreshold(_ item: Item) -> Double {
            max(ParagraphBuilder.indentMinimum, ParagraphBuilder.indentFontFactor * (item.fontSize > 0 ? item.fontSize : body))
        }

        func gapLimit(_ item: Item) -> Double {
            ParagraphBuilder.gapFactor * pitch * max(1, item.fontSize / body)
        }

        func isLarger(_ item: Item) -> Bool { item.fontSize >= ParagraphBuilder.headingSizeFactor * body }

        /// How far `c` sits below `p`, bottom to bottom. For two lines of one size it is the smaller of the
        /// bottom-to-bottom and top-to-top distances: a superscript footnote marker can stretch one edge of a line's
        /// box ("inflation.¹⁶" reaching 7 pt lower than its neighbors), which alone must not look like a paragraph
        /// gap; a real gap moves both edges. Lines of different sizes have different heights, so only bottoms count.
        func drop(_ p: Item, _ c: Item) -> Double {
            let bottoms = c.maxY - p.maxY
            guard abs(p.fontSize - c.fontSize) <= 0.5 else { return bottoms }
            return min(bottoms, c.minY - p.minY)
        }
    }

    // MARK: - Page column

    /// The column's left edge on each page. Books often mirror margins on left and right pages, so the measured
    /// median (`layout.columnLeft`) can miss a page's real edge: when no line on the page sits at it, use the
    /// smallest left edge shared by two or more lines on that page.
    func pageLefts(_ items: [Item], _ m: Metrics) -> [Int: Double] {
        var lefts: [Int: [Double]] = [:]
        for item in items where item.rect != nil && !m.isLarger(item) {
            lefts[item.page, default: []].append(item.minX)
        }
        var result: [Int: Double] = [:]
        for (page, xs) in lefts {
            let sorted = xs.sorted()
            if sorted.contains(where: { abs($0 - m.columnLeft) <= Self.edgeTolerance }) {
                result[page] = m.columnLeft
            } else if let shared = sorted.first(where: { x in
                sorted.filter { abs($0 - x) <= Self.edgeTolerance }.count >= 2
            }) {
                result[page] = shared
            } else {
                result[page] = m.columnLeft
            }
        }
        return result
    }

    // MARK: - Roles

    func markHeadings(_ items: inout [Item], _ m: Metrics) {
        // Larger type: a heading unless it is a long run of lines in one size (body text set large).
        var i = 0
        while i < items.count {
            guard m.isLarger(items[i]) else { i += 1; continue }
            var j = i + 1
            while j < items.count, m.isLarger(items[j]), abs(items[j].fontSize - items[i].fontSize) <= 0.5 { j += 1 }
            if j - i <= Self.maxHeadingRun {
                for k in i..<j { items[k].isHeading = true }
            }
            i = j
        }

        // Bold, short and standing alone: a block of up to 3 such lines separated from its neighbors.
        i = 0
        while i < items.count {
            guard !items[i].isHeading, isBoldShort(items[i], m) else { i += 1; continue }
            var j = i + 1
            while j < items.count, j - i < 3, !items[j].isHeading, isBoldShort(items[j], m),
                  items[j].page == items[i].page, abs(items[j].fontSize - items[i].fontSize) <= 0.5,
                  !Self.endsSentence(items[j - 1].text),
                  items[j].rect == nil || items[j - 1].rect == nil
                    || items[j].maxY - items[j - 1].maxY <= m.gapLimit(items[j]) {
                j += 1
            }
            if separatedAbove(items, i, m) && separatedBelow(items, j - 1, m) {
                for k in i..<j { items[k].isHeading = true }
            }
            i = j
        }
    }

    private func isBoldShort(_ item: Item, _ m: Metrics) -> Bool {
        guard item.isBold, item.fontSize >= 0.9 * m.body else { return false }
        if let last = item.text.last, ",;-‐".contains(last) { return false }
        if item.rect != nil, m.hasColumn { return item.width < Self.boldHeadingMaxWidth * m.columnWidth }
        return item.text.count <= Self.boldHeadingMaxCharacters
    }

    /// Nothing runs into line `i` from above: chapter start, page start, a heading, a gap, or a finished paragraph.
    private func separatedAbove(_ items: [Item], _ i: Int, _ m: Metrics) -> Bool {
        guard i > 0 else { return true }
        let p = items[i - 1], c = items[i]
        if p.page != c.page || p.isHeading { return true }
        guard p.rect != nil, c.rect != nil, m.hasColumn else { return Self.endsSentence(p.text) }
        if m.drop(p, c) > m.gapLimit(c) { return true }
        return isShort(p) && Self.endsSentence(p.text)
    }

    /// Line `i` does not run into the next line: chapter or page end, a heading, a gap, an indent or plain text.
    private func separatedBelow(_ items: [Item], _ i: Int, _ m: Metrics) -> Bool {
        guard i + 1 < items.count else { return true }
        let c = items[i], n = items[i + 1]
        if n.page != c.page || n.isHeading || !n.isBold { return true }
        guard c.rect != nil, n.rect != nil, m.hasColumn else { return false }
        if m.drop(c, n) > m.gapLimit(n) { return true }
        return n.minX - n.regionLeft > m.indentThreshold(n)
    }

    /// Block quotes: 2+ consecutive lines on one page sharing a left edge inset from the column (the first line may
    /// be indented further), right edge inset too but not far more than the left (a run of indented one-line
    /// dialogue paragraphs has a ragged right edge far from the column), at least half the column wide, and not
    /// every line ending a sentence (dialogue again).
    func markQuotes(_ items: inout [Item], _ m: Metrics) {
        var id = 0
        var i = 0
        func candidate(_ k: Int) -> Bool {
            let it = items[k]
            return it.rect != nil && !it.isHeading && it.minX - it.pageLeft > m.indentThreshold(it)
        }
        while i + 1 < items.count {
            guard candidate(i), candidate(i + 1), items[i + 1].page == items[i].page,
                  items[i + 1].minX <= items[i].minX + Self.edgeTolerance else { i += 1; continue }
            let quoteLeft = items[i + 1].minX
            var j = i + 2
            while j < items.count, items[j].page == items[i].page, candidate(j),
                  abs(items[j].minX - quoteLeft) <= Self.edgeTolerance { j += 1 }
            let run = i..<j
            let quoteRight = run.map { items[$0].maxX }.max() ?? quoteLeft
            let leftInset = quoteLeft - items[i].pageLeft
            let rightInset = items[i].pageLeft + m.columnWidth - quoteRight
            let threshold = m.indentThreshold(items[i + 1])
            let accepted = rightInset > threshold
                && rightInset <= 2 * leftInset + threshold
                && items[i].minX - quoteLeft <= Self.quoteFirstLineIndents * threshold
                && quoteRight - quoteLeft >= Self.quoteMinWidth * m.columnWidth
                && !run.allSatisfy { Self.endsSentence(items[$0].text) }
            if accepted {
                for k in run {
                    items[k].role = .quote(id)
                    items[k].regionLeft = quoteLeft
                    items[k].regionWidth = quoteRight - quoteLeft
                }
                id += 1
                i = j
            } else {
                i += 1
            }
        }
    }

    func markCentered(_ items: inout [Item], _ m: Metrics) {
        for k in items.indices where items[k].rect != nil && !items[k].isHeading && items[k].role == .body {
            let it = items[k]
            let left = it.minX - it.pageLeft
            let right = it.pageLeft + m.columnWidth - it.maxX
            let threshold = m.indentThreshold(it)
            if left > threshold, right > threshold,
               min(left, right) >= Self.centeredMinInset * m.columnWidth,
               abs(left - right) <= max(threshold, Self.centeredSymmetry * m.columnWidth) {
                items[k].role = .centered
                items[k].regionLeft = it.minX
                items[k].regionWidth = it.width
            }
        }
    }

    /// Verse set flush at an indent (a poem quoted in the text): a run of 2+ consecutive short body lines sharing one
    /// indented left edge, without a paragraph gap between them, where a line before the last ends with soft
    /// punctuation (, ; : or a dash). Without that, a run of short indented lines is a list of bare items ("Soviet
    /// interference in Poland" / "The first meeting of the United Nations") or one-line paragraphs, which keep
    /// their breaks.
    func markVerse(_ items: inout [Item], _ m: Metrics) {
        func candidate(_ k: Int) -> Bool {
            let it = items[k]
            return it.rect != nil && !it.isHeading && it.role == .body
                && it.minX - it.regionLeft > m.indentThreshold(it) && isShort(it)
        }
        func continues(_ a: Item, _ b: Item) -> Bool {
            guard abs((b.minX - b.regionLeft) - (a.minX - a.regionLeft)) <= Self.edgeTolerance else { return false }
            guard a.page == b.page else { return true }
            return b.maxY > a.maxY && m.drop(a, b) <= m.gapLimit(b)
        }
        var id = 0, i = 0
        while i < items.count {
            guard candidate(i) else { i += 1; continue }
            var j = i + 1
            while j < items.count, candidate(j), continues(items[j - 1], items[j]) { j += 1 }
            if j - i >= 2, (i..<(j - 1)).contains(where: { Self.endsSoftly(items[$0].text) }) {
                for k in i..<j { items[k].verseRun = id }
                id += 1
            }
            i = j
        }
    }

    // MARK: - Breaks

    private func isShort(_ item: Item) -> Bool {
        item.maxX - item.regionLeft < Self.shortLineFactor * item.regionWidth
    }

    /// True when `c` starts a new paragraph after `p`.
    func startsParagraph(_ p: Item, _ c: Item, _ m: Metrics) -> Bool {
        if p.isHeading || c.isHeading {
            guard p.isHeading, c.isHeading else { return true }
            let sameStyle = p.page == c.page && abs(p.fontSize - c.fontSize) <= 0.5 && p.isBold == c.isBold
            let close = p.rect == nil || c.rect == nil
                || c.maxY - p.maxY <= Self.gapFactor * max(m.pitch, 1.2 * c.fontSize)
            return !(sameStyle && close && !Self.endsSentence(p.text))
        }
        guard p.rect != nil, c.rect != nil, m.hasColumn else {
            return Self.endsSentence(p.text) && Self.startsLikeParagraph(c.text)
        }

        // Same page and moving down: the gap counts. A page break or a jump up (next column) ignores it.
        let flows = p.page == c.page && c.maxY > p.maxY
        let gapBreak = flows && m.drop(p, c) > m.gapLimit(c)
        if p.role != c.role {
            // A centered block whose first line is nearly full width (so not itself centered) continues into its
            // centered last line when the text runs on mid-sentence ("... birth of the American" / "consumer.").
            if p.role == .centered || c.role == .centered {
                return gapBreak || p.page != c.page || !Self.wrapsMidSentence(p.text, c.text)
            }
            // A "quote" whose last line runs on mid-sentence into a lowercase body line was the narrower opening of a
            // paragraph (a chapter's first lines set in from both sides), not a quote.
            if case .quote = p.role, c.role == .body, flows, !gapBreak, Self.continuesSentence(p.text, c.text) {
                return false
            }
            // A block quote continued on the next page is a new run there; join if it keeps the same inset.
            guard case .quote = p.role, case .quote = c.role, !flows else { return true }
            let tolerance = m.indentThreshold(c)
            if abs((p.regionLeft - p.pageLeft) - (c.regionLeft - c.pageLeft)) > tolerance
                || abs(p.regionWidth - c.regionWidth) > 2 * tolerance { return true }
        }
        // Extra space where the words plainly run on ("... paying $20" / "k" / "per year") is loose typesetting, not
        // a paragraph end: the line stops without punctuation and the next starts lowercase.
        if gapBreak { return !Self.wrapsMidSentence(p.text, c.text) }
        if c.role == .centered {
            return !Self.wrapsMidSentence(p.text, c.text)
        }
        if c.minX - c.regionLeft > m.indentThreshold(c) {
            // An indented line that starts lowercase after a line that does not end a sentence is a wrap, not a new
            // paragraph: lines set narrower beside a drop cap ("... death camps," / "spoke of his surprise ..."), or
            // a centered statement whose lines are too wide to count as centered ("but paranoid" / "about what").
            return !isVerseContinuation(p, c, m) && !Self.continuesSentence(p.text, c.text)
        }
        // A page that stops well short of the fullest page ended its paragraph there (a flowing paragraph runs to the
        // page bottom), so a sentence end plus a capital on the next page is a break even when the line is full width.
        if p.page != c.page, Self.endsSentence(p.text), Self.startsLikeParagraph(c.text),
           p.rect != nil, m.fullPageBottom - p.maxY > Self.shortPageLines * m.pitch { return true }
        return isShort(p) && Self.endsSentence(p.text)
    }

    /// Inside one verse run (`markVerse`) a line continues the previous one unless that one ends a sentence. Each
    /// line would otherwise look like a one-line indented paragraph and get a paragraph pause; the poem is read in
    /// sentences instead, and its stanza breaks still come from gaps.
    private func isVerseContinuation(_ p: Item, _ c: Item, _ m: Metrics) -> Bool {
        guard let run = p.verseRun, c.verseRun == run else { return false }
        return !Self.endsSentence(p.text)
    }

    // MARK: - Text tests

    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»", "›", "*"]
    private static let openers: Set<Character> = ["\"", "'", "“", "‘", "«", "„", "(", "["]

    /// Ends with . ! ? or …, optionally followed by closing quotes or brackets.
    static func endsSentence(_ text: String) -> Bool {
        var s = Substring(text)
        while let last = s.last, closers.contains(last) || last.isWhitespace { s = s.dropLast() }
        guard let last = s.last else { return false }
        return ".!?…".contains(last)
    }

    /// Ends with , ; : or a dash, optionally followed by closing quotes: a pause that does not end a sentence.
    static func endsSoftly(_ text: String) -> Bool {
        var s = Substring(text)
        while let last = s.last, closers.contains(last) || last.isWhitespace { s = s.dropLast() }
        guard let last = s.last else { return false }
        return ",;:—–-".contains(last)
    }

    /// Starts with an uppercase letter or an opening quote or bracket.
    static func startsLikeParagraph(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return first.isUppercase || openers.contains(first)
    }

    /// `next` carries on the sentence of `text`: it starts with a lowercase letter and `text` does not end a sentence.
    static func continuesSentence(_ text: String, _ next: String) -> Bool {
        guard let first = next.first, first.isLowercase else { return false }
        return !endsSentence(text)
    }

    /// A centered line clearly continues on the next one: it ends without punctuation (or with a hyphen) and the
    /// next line starts with a lowercase letter.
    static func wrapsMidSentence(_ text: String, _ next: String) -> Bool {
        guard let last = text.last, let first = next.first else { return false }
        return (last.isLetter || last.isNumber || last == "-") && first.isLowercase
    }
}
