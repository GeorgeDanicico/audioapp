import Foundation

/// Finds the printed table of contents: which pages (0-based, ascending, contiguous) hold it.
///
/// Rules:
/// - Only the first `max(20, 10% of pages)` pages are searched for the start (capped at the page count).
/// - Per page, "footer" lines (just a page number) and very short lines (< 3 characters) are ignored.
///   Of the remaining lines, a line is "numbered" when it ends in a page number (1-4 digits, or a Roman
///   numeral) after dot leaders / a tab / 2+ spaces, or after a single space when the number is Arabic
///   with at most 3 digits and the text before it is not a bare "Chapter 1" style label.
/// - A page "looks like contents" when numbered lines are >= 40% of the remaining lines and there are at
///   least `minNumberedLines` (3), or `minNumberedLinesWithHeading` (2) when it has a contents heading.
/// - A contents heading is a short line among the first 5 non-footer lines whose text, lowercased and
///   without punctuation, is "contents", "table of contents" (optionally followed by "continued"/"cont").
/// - The start is the first page with a heading that looks like contents; otherwise the first page that
///   looks like contents without one. Following pages are added while they have a numbered share >= 40%
///   with at least 2 numbered lines (a "continued" heading is accepted on such a page too).
/// - Contents without page numbers (only when no page qualifies above):
///   - a contents heading followed by at least `minTitleLines` lines, >= 80% of them title-like (at most
///     10 words and 60 characters) with a median length of at most 40 characters; following pages are
///     added while they are such lists (3+ lines) in the same style: font size, left edge (6 pt) and weight;
///   - without a heading, only with a strong signal: title-like pages whose lines include a run of chapter
///     numbers "1. …", "2. …", … (at least 5, starting at 1, continued across pages), numbered lines being
///     at least half of the lines.
public struct TOCLocator: Sendable {
    public var minNumberedLines = 3
    public var minNumberedLinesWithHeading = 2
    public var minNumberedShare = 0.4

    public init() {}

    public func locate(in document: ExtractedDocument) -> [Int]? {
        let pages = document.pages
        guard !pages.isEmpty else { return nil }
        let scanCount = min(pages.count, max(20, Int((Double(pages.count) * 0.1).rounded(.up))))
        // Only the pages searched for the start are analyzed up front; continuation pages are analyzed one at a
        // time below. `locateTitleList` reads `stats` below `scanCount` only.
        let stats = pages[..<scanCount].map { analyze($0) }

        func qualifies(_ s: PageStats) -> Bool {
            guard s.share >= minNumberedShare else { return false }
            return s.numbered >= (s.hasHeading ? minNumberedLinesWithHeading : minNumberedLines)
        }

        let candidates = (0..<scanCount).filter { qualifies(stats[$0]) }
        guard let start = candidates.first(where: { stats[$0].hasHeading }) ?? candidates.first else {
            return locateTitleList(pages, scanCount: scanCount, stats: stats)
                ?? locateNumberedTitleRun(pages, scanCount: scanCount)
        }

        var result = [start]
        var next = start + 1
        while next < pages.count {
            let s = analyze(pages[next])
            guard s.share >= minNumberedShare, s.numbered >= 2 else { break }
            result.append(next)
            next += 1
        }
        return result
    }

    // MARK: - Contents without page numbers

    /// A list line: at most `maxTitleWords` words and `maxTitleLength` characters.
    public var maxTitleWords = 10
    public var maxTitleLength = 60
    /// Share of a page's list lines that must be title-like, and the longest median line length (body
    /// text lines are full width, about 60-80 characters).
    public var minTitleShare = 0.8
    public var maxMedianTitleLength = 40
    /// Title lines needed under a contents heading (on its page), and on each continuation page.
    public var minTitleLines = 5
    public var minContinuationTitleLines = 3
    /// Lines in a run "1. …", "2. …", … needed for a contents page without heading and page numbers.
    public var minNumberedRun = 5

    private struct TitleListStats {
        var count: Int
        var titleLike: Int
        var medianLength: Int
        /// Most common font size of the title-like lines (rounded to 0.5 pt).
        var size: Double?
        /// Most common left x of the title-like lines (rounded to 2 pt), and whether most of them are bold.
        var left: Double?
        var bold = false
        func looksLikeList(minLines: Int, share: Double, maxMedian: Int) -> Bool {
            count >= minLines && Double(titleLike) >= share * Double(count) && medianLength <= maxMedian
        }
    }

    private func titleListStats(_ lines: [String], sizes: [Double], xs: [Double]? = nil,
                                bolds: [Bool]? = nil) -> TitleListStats {
        let isTitle = lines.map { $0.count <= maxTitleLength && $0.split(separator: " ").count <= maxTitleWords }
        let lengths = lines.map(\.count).sorted()
        func mostCommon(_ w: [Double: Int]) -> Double? {
            w.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
        }
        var weights: [Double: Int] = [:], lefts: [Double: Int] = [:]
        var boldCount = 0
        for (i, t) in isTitle.enumerated() where t {
            weights[(sizes[i] * 2).rounded() / 2, default: 0] += 1
            if let xs { lefts[(xs[i] / 2).rounded() * 2, default: 0] += 1 }
            if bolds?[i] == true { boldCount += 1 }
        }
        let titleLike = isTitle.filter { $0 }.count
        return TitleListStats(count: lines.count, titleLike: titleLike,
                              medianLength: lengths.isEmpty ? 0 : lengths[lengths.count / 2],
                              size: mostCommon(weights), left: mostCommon(lefts), bold: boldCount * 2 > titleLike)
    }

    private func listLines(_ page: PageText) -> (texts: [String], sizes: [Double], xs: [Double], bolds: [Bool]) {
        let kept = page.lines.filter { l in
            let t = l.text.trimmingCharacters(in: .whitespaces)
            return t.count >= 2 && !Self.isBarePageNumber(t)
        }
        return (kept.map { $0.text.trimmingCharacters(in: .whitespaces) }, kept.map(\.fontSize),
                kept.map { Double($0.bounds?.minX ?? 0) }, kept.map(\.isBold))
    }

    /// A "Contents" heading followed by a run of short title-like lines (no page numbers), extended over
    /// following pages of title-like lines in the same font size.
    private func locateTitleList(_ pages: [PageText], scanCount: Int, stats: [PageStats]) -> [Int]? {
        for p in 0..<scanCount where stats[p].hasHeading {
            let (allTexts, allSizes, allXs, allBolds) = listLines(pages[p])
            guard let h = allTexts.prefix(5).firstIndex(where: { Self.isContentsHeading($0) }) else { continue }
            let first = titleListStats(Array(allTexts[(h + 1)...]), sizes: Array(allSizes[(h + 1)...]),
                                       xs: Array(allXs[(h + 1)...]), bolds: Array(allBolds[(h + 1)...]))
            guard first.looksLikeList(minLines: minTitleLines, share: minTitleShare, maxMedian: maxMedianTitleLength),
                  let size = first.size else { continue }
            var result = [p]
            var next = p + 1
            while next < pages.count {
                let (t, z, x, b) = listLines(pages[next])
                let s = titleListStats(t, sizes: z, xs: x, bolds: b)
                // Same list style: font size, left edge and weight of the entries (an epigraph poem after the
                // contents is short lines too, but set differently).
                guard s.looksLikeList(minLines: minContinuationTitleLines, share: minTitleShare,
                                      maxMedian: maxMedianTitleLength),
                      let nextSize = s.size, abs(nextSize - size) <= 0.5, s.bold == first.bold,
                      let a = s.left, let b0 = first.left, abs(a - b0) <= 6 else { break }
                result.append(next)
                next += 1
            }
            return result
        }
        return nil
    }

    private static let leadingNumber = try! NSRegularExpression(pattern: "^(\\d{1,3})[.):]?\\s+\\p{L}")

    static func leadingNumber(_ s: String) -> Int? {
        guard let m = leadingNumber.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return Int(s[r])
    }

    /// No heading and no page numbers: title-like pages whose lines include a run "1. …", "2. …", …
    /// (chapter numbers) of at least `minNumberedRun`, starting at 1 and continued over following pages,
    /// with numbered lines at least half of all lines.
    private func locateNumberedTitleRun(_ pages: [PageText], scanCount: Int) -> [Int]? {
        for p in 0..<scanCount {
            var result: [Int] = []
            var last = 0, numbered = 0, total = 0
            var q = p
            while q < pages.count {
                let (texts, sizes, _, _) = listLines(pages[q])
                let nums = texts.compactMap(Self.leadingNumber)
                guard let firstNum = nums.first, firstNum == last + 1,
                      zip(nums, nums.dropFirst()).allSatisfy({ $1 == $0 + 1 }),
                      titleListStats(texts, sizes: sizes).looksLikeList(
                        minLines: 1, share: minTitleShare, maxMedian: maxMedianTitleLength) else { break }
                result.append(q); last = nums.last!; numbered += nums.count; total += texts.count
                q += 1
            }
            if last >= minNumberedRun, numbered * 2 >= total { return result }
        }
        return nil
    }

    // MARK: - Page analysis

    private struct PageStats {
        var hasHeading: Bool
        var numbered: Int
        var considered: Int
        var share: Double { considered == 0 ? 0 : Double(numbered) / Double(considered) }
    }

    private func analyze(_ page: PageText) -> PageStats {
        let texts = page.lines.map { $0.text.trimmingCharacters(in: .whitespaces) }
        let content = texts.filter { $0.count >= 3 && !Self.isBarePageNumber($0) }
        let hasHeading = content.prefix(5).contains { Self.isContentsHeading($0) }
        let body = content.filter { !Self.isContentsHeading($0) }
        let numbered = body.filter { Self.endsWithPageNumber($0) }.count
        return PageStats(hasHeading: hasHeading, numbered: numbered, considered: body.count)
    }

    private static let roman = "[ivxlcdmIVXLCDM]{1,8}"
    private static let bareNumber = try! NSRegularExpression(
        pattern: "^[\\-–—\\s\\[(]*(\\d{1,4}|\(roman))[\\-–—\\s\\])]*$")
    private static let leaderEnding = try! NSRegularExpression(
        pattern: "\\S.*?(?:[.…·_]{2,}|\\.\\s\\.|\\t|\\s{2,})\\s*[.…·_]*\\s*(\\d{1,4}|\(roman))\\s*$")
    private static let spaceEnding = try! NSRegularExpression(
        pattern: "^(\\S.*\\S)\\s(\\d{1,3})$")
    static let labelWords: Set<String> = [
        "chapter", "part", "section", "book", "page", "pages", "figure", "fig.", "table", "volume",
        "vol.", "no.", "article", "lecture", "appendix", "step", "item", "plate", "act", "scene",
    ]

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func isBarePageNumber(_ s: String) -> Bool { matches(bareNumber, s) }

    /// A necessary condition for `endsWithPageNumber`: both regexes need a number (digits, or Roman letters)
    /// at the end, after optional trailing whitespace, directly preceded by whitespace or a dot leader
    /// character. The number is the whole trailing run, since the character before it is not a digit
    /// or Roman letter. Whitespace here is a superset of the regexes' `\s`, so no accepted line is rejected.
    static func canEndWithPageNumber(_ s: String) -> Bool {
        var scalars = s.unicodeScalars[...]
        while let last = scalars.last, last.properties.isWhitespace { scalars = scalars.dropLast() }
        guard let last = scalars.last else { return false }
        let isDigit: (Unicode.Scalar) -> Bool = { $0.properties.generalCategory == .decimalNumber }
        let isRoman: (Unicode.Scalar) -> Bool = { "ivxlcdmIVXLCDM".unicodeScalars.contains($0) }
        let inRun = isDigit(last) ? isDigit : (isRoman(last) ? isRoman : nil)
        guard let inRun else { return false }
        while let l = scalars.last, inRun(l) { scalars = scalars.dropLast() }
        guard let before = scalars.last else { return false }
        return before.properties.isWhitespace || ".…·_".unicodeScalars.contains(before)
    }

    static func endsWithPageNumber(_ s: String) -> Bool {
        canEndWithPageNumber(s) && endsWithPageNumberByRegex(s)
    }

    /// The regex rules alone, without the quick pre-check.
    static func endsWithPageNumberByRegex(_ s: String) -> Bool {
        if matches(leaderEnding, s) { return true }
        let range = NSRange(s.startIndex..., in: s)
        guard let m = spaceEnding.firstMatch(in: s, range: range),
              let r = Range(m.range(at: 1), in: s) else { return false }
        let title = String(s[r])
        guard title.count >= 3 else { return false }
        let lastWord = title.split(separator: " ").last.map { $0.lowercased() } ?? ""
        return !labelWords.contains(lastWord)
    }

    static func isContentsHeading(_ s: String) -> Bool {
        guard s.count <= 40 else { return false }
        let words = s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        var w = words[...]
        if w.starts(with: ["table", "of"]) { w = w.dropFirst(2) }
        guard w.first == "contents" || w.first == "content" && words.count == 1 else { return false }
        w = w.dropFirst()
        return w.isEmpty || w == ["continued"] || w == ["cont"]
    }
}
