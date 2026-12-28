import Foundation
import CoreGraphics

/// Step 2: drops page numbers and running headers/footers.
///
/// Furniture lives at the edges of a page, in the top and bottom zones of `BookLayout`. Each page is judged as a
/// whole (all its lines, also those of a neighbouring chapter), then the chapter's lines are looked up:
/// 1. Page numbers in a zone are dropped: `12`, `- 12 -`, `— 12 —`, `[12]`, `Page 12`, `Page 12 of 300`,
///    `12 | Title`, `Title | 12`, lowercase Roman numerals (uppercase Roman only in the bottom zone). A line much
///    larger than body text (a chapter number) is never a page number. One that looks like body text (rule 3: a
///    paragraph ending in `1984` or `mix`) is kept, unless a page within `sequenceWindow` pages has a page number
///    with the same value minus page index.
/// 2. Then the zones are peeled from the page edge inwards (top zone downwards, bottom zone upwards). A line is a
///    running head when its `LayoutProfiler.headKey` is in `layout.runningHeadKeys`; or it equals the chapter title
///    or a heading seen elsewhere in the book (via `TitleNormalizer`); or it sits on the same row as a page number;
///    or (top zone only) it is smaller or in another font than body text and followed by a gap of more than
///    `gapFactor` line pitches and neither ends a sentence nor is an attribution (`— Shakespeare`), as epigraphs
///    do. A heading-sized line (`headingScale`) is a running head only by its key or the chapter title. Peeling stops at the first line that is not furniture, so nothing below real text
///    is ever dropped as a header.
/// 3. Protection: a candidate that looks like body text (body font size, aligned to the column, and within
///    `closeFactor` line pitches of the next body line, or of the previous one in the bottom zone) is kept. This
///    keeps the first line of an opening page that sits high, a one-line last paragraph near the bottom, and a
///    refrain that repeats in the zones. The first line of the chapter is also exempt from the font/gap rule.
/// Lines without bounds: only exact page-number patterns and exact running-head keys at the very top or bottom
/// of their page are dropped, and a warning is added once.
public struct FurnitureFilter: Sendable {
    /// A top-zone line in a smaller or different font must be followed by more than this many line pitches.
    public static let gapFactor = 1.5
    /// A body-like line within this many line pitches of its neighbouring body line is protected.
    public static let closeFactor = 1.8
    /// A page-number line may be at most this many times the body size.
    public static let maxPageNumberScale = 1.25
    /// A line at least this many times the body size is a heading.
    static let headingScale = 1.15
    /// How many pages away a page number can confirm another one.
    static let sequenceWindow = 3
    /// At most this many lines are peeled from each edge of a page without positions.
    static let maxTextOnlyPeel = 3

    public static let noBoundsWarning =
        "Some lines have no position: page numbers and running heads were removed by exact text only."

    public init() {}

    /// The book-wide heading scan, stored in `BookLayout.headingKeys`.
    static func headingKeys(document: ExtractedDocument, layout: BookLayout) -> [String] {
        Context.headingKeys(document: document, layout: layout)
    }

    public func filter(lines: [LineRecord], document: ExtractedDocument, layout: BookLayout,
                       chapterTitle: String? = nil) -> LineFilterResult {
        guard !lines.isEmpty else { return LineFilterResult(lines: lines) }
        let context = Context(lines: lines, document: document, layout: layout, chapterTitle: chapterTitle)

        var decisions: [Int: [Int: RemovalReason]] = [:]
        var kept: [LineRecord] = []
        var removed: [RemovedLine] = []
        var usedTextOnly = false
        for line in lines {
            guard document.pages.indices.contains(line.pageIndex) else { kept.append(line); continue }
            let page = document.pages[line.pageIndex]
            let textOnly = page.lines.contains { $0.bounds == nil }
            if textOnly { usedTextOnly = true }
            if decisions[line.pageIndex] == nil {
                decisions[line.pageIndex] = textOnly ? context.judgeByText(page) : context.judgeByLayout(page)
            }
            if let reason = decisions[line.pageIndex]?[line.lineIndex] {
                removed.append(RemovedLine(position: TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex),
                                           text: line.text, reason: reason))
            } else {
                kept.append(line)
            }
        }
        return LineFilterResult(lines: kept, removed: removed, warnings: usedTextOnly ? [Self.noBoundsWarning] : [])
    }

    // MARK: - Page numbers

    /// True for a page-number line: `12`, `- 12 -`, `[12]`, `Page 12`, `Page 12 of 300`, `12 | Title`,
    /// `Title | 12`, lowercase Roman numerals, and uppercase ones when `allowUpperRoman`.
    static func isPageNumber(_ text: String, allowUpperRoman: Bool) -> Bool {
        pageNumberValue(text, allowUpperRoman: allowUpperRoman) != nil
    }

    /// The number of a page-number line (see `isPageNumber`), or nil for any other line.
    private static func pageNumberValue(_ text: String, allowUpperRoman: Bool) -> Int? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func core(_ s: String) -> Int? {
            let s = s.trimmingCharacters(in: .whitespaces)
            return arabicValue(s) ?? romanValue(s, allowUpper: allowUpperRoman)
        }
        if let n = core(t) { return n }
        if t.count >= 3, let first = t.first, let last = t.last {
            let dashes: Set<Character> = ["-", "‐", "‒", "–", "—", "−", "~"]
            if (dashes.contains(first) && dashes.contains(last)) || (first == "[" && last == "]")
                || (first == "(" && last == ")") {
                if let n = core(String(t.dropFirst().dropLast())) { return n }
            }
        }
        let words = t.split(whereSeparator: \.isWhitespace).map(String.init)
        let pageWords: Set<String> = ["page", "p.", "pg", "pg.", "pp.", "seite", "página", "pagina"]
        if let w = words.first, pageWords.contains(w.lowercased()) {
            if words.count == 2, let n = core(words[1]) { return n }
            if words.count == 4, let n = arabicValue(words[1]), words[2].lowercased() == "of",
               arabicValue(words[3]) != nil { return n }
        }
        for sep in ["|", "·", "•", "∙", "‧"] where t.contains(sep) {
            let parts = t.components(separatedBy: sep)
            guard parts.count == 2 else { continue }
            let a = parts[0].trimmingCharacters(in: .whitespaces), b = parts[1].trimmingCharacters(in: .whitespaces)
            func titleLike(_ s: String) -> Bool { s.count <= 80 && s.contains { $0.isLetter } }
            if let n = core(a), titleLike(b) { return n }
            if let n = core(b), titleLike(a) { return n }
        }
        return nil
    }

    private static func arabicValue(_ s: String) -> Int? {
        (1...4).contains(s.count) && s.allSatisfy { ("0"..."9").contains($0) } ? Int(s) : nil
    }

    /// A canonical Roman numeral of up to 8 letters, all lowercase (or all uppercase when allowed).
    private static func romanValue(_ s: String, allowUpper: Bool) -> Int? {
        guard (1...8).contains(s.count) else { return nil }
        let lower = s.lowercased()
        guard s == lower || (allowUpper && s == s.uppercased()) else { return nil }
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        var total = 0, previous = 0
        for ch in lower.reversed() {
            guard let v = values[ch] else { return nil }
            if v < previous { total -= v } else { total += v; previous = v }
        }
        guard total > 0 else { return nil }
        let table: [(Int, String)] = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
                                      (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var rest = total, canonical = ""
        for (amount, symbol) in table { while rest >= amount { canonical += symbol; rest -= amount } }
        return canonical == lower ? total : nil
    }

    // MARK: - Context

    private enum Zone { case top, bottom }

    private struct Context {
        let layout: BookLayout
        /// The whole book, to check a page number against its neighbours.
        let pages: [PageText]
        let body: Double
        let pitch: Double
        let keys: Set<String>
        let titleKey: String?
        let sectionKeys: Set<String>
        let bodyFontName: String?
        /// The chapter's first line: exempt from the font/gap rule (it may sit high on the opening page).
        let firstLine: TextPosition?

        init(lines: [LineRecord], document: ExtractedDocument, layout: BookLayout, chapterTitle: String?) {
            self.layout = layout
            pages = document.pages
            body = layout.bodyFontSize > 0 ? layout.bodyFontSize : document.bodyFontSize
            pitch = layout.linePitch > 0 ? layout.linePitch : body * 1.2
            keys = Set(layout.runningHeadKeys.filter { !$0.isEmpty })
            titleKey = chapterTitle.flatMap { Self.titleKey($0) }
            firstLine = lines.first.map { TextPosition(pageIndex: $0.pageIndex, lineIndex: $0.lineIndex) }

            // Headings seen anywhere in the book (outside the zones): stored in the layout when profiled,
            // else scanned now. The outline's titles are added here, as the outline can change after the
            // layout was saved.
            var sections = Set(layout.headingKeys ?? Self.headingKeys(document: document, layout: layout))
            for title in document.outline ?? [] {
                if let k = Self.titleKey(title.title) { sections.insert(k) }
            }
            let bodySize = body
            sectionKeys = sections

            // The most common font name among body-size lines of the chapter.
            var names: [String: Int] = [:]
            for line in lines where abs(line.fontSize - bodySize) <= 0.5 {
                if let n = line.fontName { names[n, default: 0] += 1 }
            }
            bodyFontName = names.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key
        }

        /// Normalized texts of the large or bold short lines outside the zones, sorted. Depends only on the
        /// document's lines and the layout's body size and zones.
        static func headingKeys(document: ExtractedDocument, layout: BookLayout) -> [String] {
            let bodySize = layout.bodyFontSize > 0 ? layout.bodyFontSize : document.bodyFontSize
            var sections = Set<String>()
            for page in document.pages {
                for line in page.lines {
                    guard let b = line.bounds, line.text.count <= 80,
                          zone(b, page: page, layout: layout) == nil else { continue }
                    let large = line.fontSize >= bodySize * FurnitureFilter.headingScale
                    let boldHeading = line.isBold && line.fontSize >= bodySize - 0.5
                    guard large || boldHeading, !TitleNormalizer.isLabelOnly(line.text),
                          let k = titleKey(line.text) else { continue }
                    sections.insert(k)
                }
            }
            return sections.sorted()
        }

        /// Normalized title for comparison, or nil when too short to compare safely.
        static func titleKey(_ text: String) -> String? {
            let k = TitleNormalizer.normalize(text)
            return k.count >= 3 && k.contains(where: \.isLetter) ? k : nil
        }

        static func zone(_ b: CGRect, page: PageText, layout: BookLayout) -> Zone? {
            guard page.height > 0 else { return nil }
            let mid = Double(b.midY)
            if mid < layout.topZone * page.height { return .top }
            if mid > (1 - layout.bottomZone) * page.height { return .bottom }
            return nil
        }

        // MARK: Pages with positions

        func judgeByLayout(_ page: PageText) -> [Int: RemovalReason] {
            let items = page.lines.filter { $0.bounds != nil }.sorted {
                let a = $0.bounds!, b = $1.bounds!
                return a.minY != b.minY ? a.minY < b.minY : (a.minX != b.minX ? a.minX < b.minX : $0.lineIndex < $1.lineIndex)
            }
            var reasons: [Int: RemovalReason] = [:]
            var top: [LineRecord] = [], bottom: [LineRecord] = []
            for line in items {
                switch Self.zone(line.bounds!, page: page, layout: layout) {
                case .top: top.append(line)
                case .bottom: bottom.append(line)
                case nil: break
                }
            }

            // 1. Page numbers anywhere in a zone.
            let candidates = pageNumberLines(page)
            var numbers: [LineRecord] = []
            for (line, value, zone) in candidates
            where !looksLikeBody(line, zone: zone, items: items, numbers: candidates.map(\.line))
                || isInSequence(value, pageIndex: line.pageIndex) {
                reasons[line.lineIndex] = .pageNumber
                numbers.append(line)
            }

            // 2. Running heads, peeled from each edge inwards.
            for line in top {
                if reasons[line.lineIndex] != nil { continue }
                guard isRunningHead(line, zone: .top, items: items, numbers: numbers) else { break }
                reasons[line.lineIndex] = .runningHeader
            }
            for line in bottom.reversed() {
                if reasons[line.lineIndex] != nil { continue }
                guard isRunningHead(line, zone: .bottom, items: items, numbers: numbers) else { break }
                reasons[line.lineIndex] = .runningFooter
            }
            return reasons
        }

        /// The lines in a zone that read as a page number, with their value.
        private func pageNumberLines(_ page: PageText) -> [(line: LineRecord, value: Int, zone: Zone)] {
            page.lines.compactMap { line in
                guard let b = line.bounds, line.fontSize <= body * FurnitureFilter.maxPageNumberScale,
                      let zone = Self.zone(b, page: page, layout: layout),
                      let value = FurnitureFilter.pageNumberValue(line.text, allowUpperRoman: zone == .bottom)
                else { return nil }
                return (line, value, zone)
            }
        }

        /// A page nearby numbers itself the same way: its value is as far from `value` as its index is.
        private func isInSequence(_ value: Int, pageIndex: Int) -> Bool {
            let window = FurnitureFilter.sequenceWindow
            return (max(0, pageIndex - window)...min(pages.count - 1, pageIndex + window)).contains { other in
                other != pageIndex && pageNumberLines(pages[other]).contains { $0.value - other == value - pageIndex }
            }
        }

        private func isRunningHead(_ line: LineRecord, zone: Zone, items: [LineRecord], numbers: [LineRecord]) -> Bool {
            let key = LayoutProfiler.headKey(line.text)
            var evidence = !key.isEmpty && keys.contains(key)
            // A section heading at the top of a page often matches a heading or the outline: of those, only its
            // key or the chapter's own title counts.
            let headingSized = line.fontSize >= body * FurnitureFilter.headingScale
            if !evidence { evidence = matchesTitle(line.text, orSection: !headingSized) }
            if !evidence, headingSized { return false }
            if !evidence { evidence = numbers.contains { Self.sameRow($0, line) } }
            if !evidence, zone == .top, line.text.count <= 100,
               firstLine != TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex),
               (isSmaller(line) || (isOtherFont(line) && !isAligned(line))),
               !ParagraphBuilder.endsSentence(line.text), !Self.isAttribution(line.text) {
                let next = neighbour(of: line, zone: .top, items: items, numbers: numbers)
                evidence = next.map { Double($0.bounds!.minY - line.bounds!.minY) > FurnitureFilter.gapFactor * pitch } ?? true
            }
            return evidence && !looksLikeBody(line, zone: zone, items: items, numbers: numbers)
        }

        /// Equal to the chapter title or, with `orSection`, a known heading, ignoring a page number before or after it.
        private func matchesTitle(_ text: String, orSection: Bool) -> Bool {
            guard titleKey != nil || !sectionKeys.isEmpty else { return false }
            var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            let separators: Set<String> = ["|", "·", "•", "-", "–", "—"]
            func isNumber(_ w: String) -> Bool {
                FurnitureFilter.isPageNumber(w, allowUpperRoman: false) || separators.contains(w)
            }
            while words.count > 1, let w = words.first, isNumber(w) { words.removeFirst() }
            while words.count > 1, let w = words.last, isNumber(w) { words.removeLast() }
            guard let k = Self.titleKey(words.joined(separator: " ")) else { return false }
            return k == titleKey || (orSection && sectionKeys.contains(k))
        }

        /// A dash, then a letter: the name under an epigraph.
        private static func isAttribution(_ text: String) -> Bool {
            let t = text.trimmingCharacters(in: .whitespaces)
            guard let dash = t.first, "—–―-".contains(dash) else { return false }
            return t.dropFirst().drop(while: \.isWhitespace).first?.isLetter == true
        }

        private func isBodySize(_ line: LineRecord) -> Bool {
            abs(line.fontSize - body) <= max(0.5, 0.05 * body)
        }

        private func isSmaller(_ line: LineRecord) -> Bool {
            line.fontSize < body - max(0.5, 0.08 * body)
        }

        private func isOtherFont(_ line: LineRecord) -> Bool {
            guard let name = line.fontName, let bodyName = bodyFontName else { return false }
            return name != bodyName
        }

        /// Starts at the column's left edge, or indented by at most a few ems (a paragraph's first line).
        private func isAligned(_ line: LineRecord) -> Bool {
            guard let b = line.bounds, layout.columnWidth > 0 else { return false }
            let x = Double(b.minX)
            return x >= layout.columnLeft - max(4, 0.5 * body) && x <= layout.columnLeft + 4 * body
        }

        /// Body font, aligned to the column, and close to the next (top zone) or previous (bottom zone) body line.
        private func looksLikeBody(_ line: LineRecord, zone: Zone, items: [LineRecord], numbers: [LineRecord]) -> Bool {
            guard isBodySize(line), isAligned(line),
                  let other = neighbour(of: line, zone: zone, items: items, numbers: numbers),
                  isBodySize(other) else { return false }
            return abs(Double(other.bounds!.minY - line.bounds!.minY)) <= FurnitureFilter.closeFactor * pitch
        }

        /// The nearest line below (top zone) or above (bottom zone), skipping page numbers and lines on the same row.
        private func neighbour(of line: LineRecord, zone: Zone, items: [LineRecord], numbers: [LineRecord]) -> LineRecord? {
            let numberIndexes = Set(numbers.map(\.lineIndex))
            let candidates = items.filter { other in
                other.lineIndex != line.lineIndex && !numberIndexes.contains(other.lineIndex) && !Self.sameRow(other, line)
                    && (zone == .top ? other.bounds!.minY > line.bounds!.minY : other.bounds!.minY < line.bounds!.minY)
            }
            return zone == .top ? candidates.first : candidates.last
        }

        /// Two lines on the same row: their vertical centres are within half the taller line's height.
        static func sameRow(_ a: LineRecord, _ b: LineRecord) -> Bool {
            guard let ra = a.bounds, let rb = b.bounds else { return false }
            return abs(Double(ra.midY - rb.midY)) <= 0.5 * Double(max(ra.height, rb.height, 1))
        }

        // MARK: Pages without positions

        /// Peels exact page numbers and exact running-head keys off the first and last lines of the page.
        func judgeByText(_ page: PageText) -> [Int: RemovalReason] {
            var reasons: [Int: RemovalReason] = [:]
            let lines = page.lines
            func judge(_ line: LineRecord, atTop: Bool) -> RemovalReason? {
                if FurnitureFilter.isPageNumber(line.text, allowUpperRoman: !atTop) { return .pageNumber }
                let key = LayoutProfiler.headKey(line.text)
                if !key.isEmpty, keys.contains(key) { return atTop ? .runningHeader : .runningFooter }
                return nil
            }
            var top = 0
            while top < min(lines.count, FurnitureFilter.maxTextOnlyPeel), let r = judge(lines[top], atTop: true) {
                reasons[lines[top].lineIndex] = r
                top += 1
            }
            var bottom = lines.count - 1
            while bottom >= top, lines.count - bottom <= FurnitureFilter.maxTextOnlyPeel,
                  let r = judge(lines[bottom], atTop: false) {
                reasons[lines[bottom].lineIndex] = r
                bottom -= 1
            }
            return reasons
        }
    }
}
