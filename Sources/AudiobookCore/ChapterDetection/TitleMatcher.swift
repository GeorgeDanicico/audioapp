import Foundation

/// Finds where each table-of-contents entry starts in the body text.
///
/// Entries are matched in order with a cursor that only moves forward, so chapters can never come out
/// of order and a title can never match the contents page itself (the cursor starts after it).
///
/// Where to look, per entry:
/// 1. When the entry has a printed page and the page offset is known: the expected page, then ±1, ±2
///    (a candidate loses `Score.perPageAway` for each page it is away from the expected one).
///    Only here may a title merely contained in a longer heading be accepted.
/// 2. Otherwise, or when nothing was found there: page by page forward from the cursor; the first page
///    with an acceptable candidate wins. The search is bounded (see `forwardLimit`), so a title that
///    is missing from its chapter (drawn as an image, say) is not found much later, for example as a
///    subheading in the Notes.
///
/// Candidates are single lines and pairs of adjacent lines (a heading split as "CHAPTER 3" + title, or
/// wrapped over two lines). See `Score` for how they are rated. Running headers are never candidates.
///
/// The page offset (PDF page index − printed page) is the most common value over confident matches;
/// one vote is enough to start using it, and a later majority overrides an early wrong match.
///
/// Not found: with an expected page, the first non-header line of that page is used (`.estimated`,
/// `headingLines` 0); without one, the entry is skipped with a warning.
public struct TitleMatcher: Sendable {
    public struct Result: Sendable, Equatable {
        /// Ordered by position.
        public var starts: [ChapterStart]
        /// For each start, the index of the entry it came from (skipped entries have no start).
        public var entryIndices: [Int] = []
        /// PDF page index minus printed page number, if learned.
        public var pageOffset: Int?
        public var warnings: [String]
    }

    public init() {}

    public func match(entries: [TOCEntry], in document: ExtractedDocument, tocPages: [Int]) -> Result {
        match(entries: entries, in: document, tocPages: tocPages, layout: Layout(document))
    }

    func match(entries: [TOCEntry], in document: ExtractedDocument, tocPages: [Int], layout: Layout) -> Result {
        var cursor = TextPosition(pageIndex: (tocPages.max() ?? -1) + 1, lineIndex: 0)
        var offsets = OffsetLearner()
        var starts: [ChapterStart] = []
        var entryIndices: [Int] = []
        var warnings: [String] = []

        for (index, entry) in entries.enumerated() {
            let title = Title(entry.title)
            let offset = offsets.current
            let expectedPage = entry.printedPage.flatMap { p in offset.map { p + $0 } }
            let nextExpectedPage = entries[(index + 1)...].lazy.compactMap(\.printedPage).first
                .flatMap { p in offset.map { p + $0 } }
            var limit = forwardLimit(entry: entry, expected: expectedPage, nextExpected: nextExpectedPage,
                                     offsetKnown: offset != nil, cursor: cursor, pageCount: layout.pageCount)
            if entry.printedPage == nil, nextExpectedPage == nil,
               let nextPaged = entries[(index + 1)...].first(where: { $0.printedPage != nil }) {
                // An entry without a page cannot lie past the next paged entry's heading, and the offset
                // that would say where that is is not known yet: stop at the first page where it matches.
                if let stop = searchForward(title: Title(nextPaged.title), after: cursor, through: limit, in: layout) {
                    limit = min(limit, stop.position.pageIndex)
                }
            } else if entry.printedPage == nil, nextExpectedPage == nil {
                // No page anywhere ahead (a contents without page numbers): the entry cannot lie past the
                // next entry's heading, so stop at the first page where one of the next few entries matches.
                // Without this, a heading missing from the text (an image, lost glyphs) would be "found" far
                // ahead, say in the Notes, and every later chapter after it would be lost.
                for next in entries[(index + 1)...].prefix(Score.boundLookahead) {
                    if let stop = searchForward(title: Title(next.title), after: cursor, through: limit, in: layout) {
                        limit = min(limit, stop.position.pageIndex)
                        break
                    }
                }
            }
            var found = expectedPage.flatMap { searchAround($0, title: title, after: cursor, in: layout) }
                ?? searchForward(title: title, after: cursor, through: limit, in: layout)

            if var f = found, f.headingLines == 2, index + 1 < entries.count,
               layout.line(f.position.pageIndex, f.position.lineIndex + 1)?.text == Title(entries[index + 1].title).text {
                // "Part One" directly followed by the next entry's own heading ("Alpha"): not one two-line heading.
                f.headingLines = 1
                found = f
            }

            if let found {
                entryIndices.append(index)
                starts.append(ChapterStart(title: entry.title, tocLabel: entry.printedLabel,
                                           position: found.position, headingLines: found.headingLines,
                                           match: found.quality))
                if found.isConfident, let printed = entry.printedPage {
                    offsets.vote(found.position.pageIndex - printed)
                }
                cursor = TextPosition(pageIndex: found.position.pageIndex,
                                      lineIndex: found.position.lineIndex + max(found.headingLines, 1))
            } else if let page = expectedPage, let position = layout.firstContentLine(on: page, from: cursor) {
                entryIndices.append(index)
                starts.append(ChapterStart(title: entry.title, tocLabel: entry.printedLabel,
                                           position: position, headingLines: 0, match: .estimated))
                warnings.append("“\(entry.title)” was not found; using the top of page \(page + 1) (estimated).")
                cursor = TextPosition(pageIndex: position.pageIndex, lineIndex: position.lineIndex + 1)
            } else {
                warnings.append("“\(entry.title)” was not found in the text and \(skipReason(entry, expectedPage, cursor, layout)); skipped.")
            }
        }
        return Result(starts: starts, entryIndices: entryIndices, pageOffset: offsets.current, warnings: warnings)
    }

    private func skipReason(_ entry: TOCEntry, _ expected: Int?, _ cursor: TextPosition, _ layout: Layout) -> String {
        guard let printed = entry.printedLabel ?? entry.printedPage.map(String.init) else {
            return "has no page number"
        }
        guard let expected else {
            return entry.printedPage == nil ? "its page \(printed) is not an Arabic page number"
                : "its page \(printed) cannot be mapped (page offset not known yet)"
        }
        if expected >= layout.pageCount { return "its expected page \(expected + 1) is past the end of the book" }
        return "its expected page \(expected + 1) lies before the previous chapter's start"
    }

    // MARK: - Search

    /// Last page the forward search may reach:
    /// - an entry with an expected page: at most `maxForwardDrift` pages past it, and no further than the
    ///   next paged entry's expected page + `windowRadius`;
    /// - a printed page but no offset yet: `printedPage + maxFrontMatterPages` past the cursor;
    /// - no page: up to the next paged entry's expected page when known; else (offset not learned yet) up to
///   the first page where the next paged entry's title is found; else (no page ahead at all) up to the
///   first page where one of the next `boundLookahead` entries is found; else the end.
    private func forwardLimit(entry: TOCEntry, expected: Int?, nextExpected: Int?, offsetKnown: Bool,
                              cursor: TextPosition, pageCount: Int) -> Int {
        let nextBound = nextExpected.map { $0 + Score.windowRadius } ?? Int.max
        var limit: Int
        if let expected {
            limit = min(expected + Score.maxForwardDrift, nextBound)
        } else if let printed = entry.printedPage, !offsetKnown {
            limit = cursor.pageIndex + printed + Score.maxFrontMatterPages
        } else {
            // No page: it cannot lie past the next paged entry's expected page.
            limit = nextExpected ?? Int.max
        }
        limit = min(limit, pageCount - 1)
        return limit
    }

    /// Best acceptable candidate on the expected page or up to `Score.windowRadius` pages around it.
    private func searchAround(_ page: Int, title: Title, after cursor: TextPosition, in layout: Layout) -> Candidate? {
        var best: Candidate?
        for p in (page - Score.windowRadius)...(page + Score.windowRadius) where p >= cursor.pageIndex {
            guard p < layout.pageCount,
                  var c = layout.bestCandidate(on: p, title: title, after: cursor, allowContained: true) else { continue }
            c.score -= Score.perPageAway * abs(p - page)
            if c.score >= Score.minimumToAccept, c.score > best?.score ?? .min { best = c }
        }
        return best
    }

    /// The best candidate on the first page (from the cursor) that has an acceptable one. A title only
    /// contained in a longer line ("The Roots of Courage" for "Courage") is not accepted here.
    private func searchForward(title: Title, after cursor: TextPosition, through limit: Int,
                               in layout: Layout) -> Candidate? {
        guard cursor.pageIndex <= limit else { return nil }
        for p in cursor.pageIndex...limit {
            if let c = layout.bestCandidate(on: p, title: title, after: cursor, allowContained: false),
               c.score >= Score.minimumToAccept {
                return c
            }
        }
        return nil
    }
}

/// A title normalized once per entry.
struct Title {
    let text: String
    let words: [String]
    /// Its digits in order: a fuzzy match must keep them ("Part 2" is not "Part 12").
    let digits: String
    /// Words of 4+ characters: a page holding fewer than half of them cannot contain the title, even
    /// fuzzily, and is skipped without scoring. Empty (no prefilter) for titles with fewer than two,
    /// since one damaged word ("Re ections") would hide the page.
    let keyWords: Set<String>

    init(_ raw: String) {
        text = TitleNormalizer.normalize(raw)
        words = text.split(separator: " ").map(String.init)
        digits = text.filter(\.isNumber)
        let long = Set(words.filter { $0.count >= 4 })
        keyWords = long.count >= 2 ? long : []
    }
}

// MARK: - Scoring

/// Points for a candidate: text match + heading signs − running-header signs.
///
/// - Text: the normalized candidate equals the normalized title (`exact`); equals it plus a short label
///   such as "Chapter 2" / "12" before it (`labelled`); is a near match by edit distance, for letters lost
///   to ligatures ("e Call We Fear") (`fuzzy`); or merely contains it, as a sentence that mentions the
///   title does (`contained`, too low to be accepted on its own).
/// - Heading signs: font larger than body, bold, all caps, short, a clear gap above (or nothing above
///   but running headers: the top of the page counts as a gap).
/// - Header signs: a running header or footer (text in the top/bottom zone that repeats there on other
///   pages, or a bare page number) is never a candidate. A small-font zone line that does not repeat
///   loses a little; a heading near the top of a page with a small margin loses nothing.
/// - No heading sign at all: a large penalty, so plain body lines are not accepted.
enum Score {
    static let exact = 100
    static let labelled = 70
    static let fuzzy = 50
    static let contained = 30

    static let largeFont = 20
    static let bold = 10
    static let allCaps = 5
    static let short = 5
    static let gapAbove = 10

    static let edgeZone = -15
    /// A candidate with no heading sign (not bold, not large, no gap above) cannot reach the minimum,
    /// so a paragraph's last line "freedom." is not the chapter "Freedom".
    static let noHeadingSign = -60

    /// Lowest total a candidate needs: an exact or labelled title on a line with a heading sign, a fuzzy
    /// one with bold or a gap plus more, a contained one only on a strong heading (and only near its
    /// expected page). A running header is never a candidate.
    static let minimumToAccept = 60
    static let perPageAway = 5
    static let windowRadius = 2
    static let maxFrontMatterPages = 60
    /// How far past its expected page a chapter heading may still be found by the forward search.
    static let maxForwardDrift = 10
    /// Entries without any page ahead are bounded by the first of this many next entries that is found.
    static let boundLookahead = 3

    /// A line is "large" from this multiple of the body font size, "small" below the second.
    static let largeFontFactor = 1.15
    static let smallFontFactor = 0.95
    /// Top and bottom share of the page treated as header / footer zone.
    static let edgeZoneShare = 0.1
    /// A gap above of at least this multiple of the body font size marks a heading
    /// (paragraph gaps in body text are about 1x).
    static let headingGapFactor = 1.5
    /// At most this many words for a heading-length line, and before a title for a "labelled" match.
    static let maxHeadingWords = 12
    static let maxLabelWords = 3
    /// Fuzzy matches need this similarity (1 − edit distance / length) and a title this long.
    static let minFuzzySimilarity = 0.8
    static let minFuzzyLength = 8
    /// Running-header text is header-like on at least this many pages.
    static let minRepeatedPages = 2
}

enum TextMatch {
    case exact, labelled, fuzzy, contained

    var points: Int {
        switch self {
        case .exact: Score.exact
        case .labelled: Score.labelled
        case .fuzzy: Score.fuzzy
        case .contained: Score.contained
        }
    }

    /// How `candidate` (normalized) matches `title`, or nil.
    static func of(_ candidate: [String], candidateText: String, title: Title) -> TextMatch? {
        let titleText = title.text, titleDigits = title.digits
        let title = title.words
        guard !title.isEmpty, !candidate.isEmpty else { return nil }
        if candidate == title { return .exact }
        if candidate.count > title.count, let at = firstIndex(of: title, in: candidate) {
            let before = candidate[..<at]
            let isLabel = at + title.count == candidate.count && before.count <= Score.maxLabelWords
                && TitleNormalizer.isLabelOnly(before.joined(separator: " "))
            return isLabel ? .labelled : .contained
        }
        guard lengthsAreClose(candidateText, titleText), titleText.count >= Score.minFuzzyLength,
              candidateText.filter(\.isNumber) == titleDigits,
              similarity(candidateText, titleText) >= Score.minFuzzySimilarity else { return nil }
        return .fuzzy
    }

    /// O(1) pre-check on UTF-8 lengths: strings this different in length cannot be similar enough.
    private static func lengthsAreClose(_ a: String, _ b: String) -> Bool {
        let (ua, ub) = (a.utf8.count, b.utf8.count)
        return Double(abs(ua - ub)) <= Double(max(ua, ub)) * (1 - Score.minFuzzySimilarity) + 2
    }

    private static func firstIndex(of needle: [String], in hay: [String]) -> Int? {
        guard let head = needle.first, needle.count <= hay.count else { return nil }
        outer: for start in 0...(hay.count - needle.count) where hay[start] == head {
            for k in 1..<needle.count where hay[start + k] != needle[k] { continue outer }
            return start
        }
        return nil
    }

    /// 1 − Levenshtein distance / longer length, on characters.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        let longer = max(x.count, y.count)
        guard longer > 0 else { return 1 }
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var previous = row[0]
            row[0] = i
            for j in 1...y.count {
                let substitution = previous + (x[i - 1] == y[j - 1] ? 0 : 1)
                previous = row[j]
                row[j] = min(substitution, row[j] + 1, row[j - 1] + 1)
            }
        }
        return 1 - Double(row[y.count]) / Double(longer)
    }
}

/// A possible chapter start found on a page.
struct Candidate {
    var position: TextPosition
    var headingLines: Int
    var score: Int
    var text: TextMatch
    var looksLikeHeading: Bool

    /// `.exact` needs exact text on a heading-like line; anything else found is `.fuzzy`.
    var quality: MatchQuality { text == .exact && looksLikeHeading ? .exact : .fuzzy }
    /// Whether this match may vote for the page offset.
    var isConfident: Bool { text != .contained && looksLikeHeading }
}

// MARK: - Offset

/// Votes for `pdfPage − printedPage`; the current offset is the most common vote, ties going to the
/// most recent one (so a later agreeing pair outvotes one early wrong match).
struct OffsetLearner {
    private var votes: [Int] = []

    mutating func vote(_ offset: Int) { votes.append(offset) }

    var current: Int? {
        var counts: [Int: Int] = [:]
        for v in votes { counts[v, default: 0] += 1 }
        var best: Int?
        for v in votes where counts[v]! >= counts[best ?? v]! { best = v }  // later votes win ties
        return best
    }
}

// MARK: - Layout facts

/// Per-line facts computed once per document: normalized text, heading and header signs.
struct Layout {
    struct LineFacts {
        var words: [String]
        var text: String
        var isLabel: Bool
        /// Font, bold and caps points (no gap, no length).
        var style: Int
        /// In the top or bottom `edgeZoneShare` of the page, in a non-large font.
        var inEdgeZone: Bool
        /// Smaller than body text (typical of running headers and footers).
        var isSmall: Bool
        var isBarePageNumber: Bool
        /// Distance from the line above (nil for the first line or without bounds).
        var spaceAbove: Double?
        /// A running header or footer: in the zone and repeated on other pages, or a bare page number.
        /// Never a candidate, never an estimated start, and transparent for "gap above".
        var isHeader = false
        /// A clear gap above, or nothing above but headers (a chapter opening the page).
        var hasGapAbove = false
        /// This line joined with the next one and normalized again (so "chapter 3" + "on the shortness of
        /// life" drops its label). Nil on the last line of a page.
        var pairWords: [String]?
        var pairText: String?

        /// A small, non-repeated line in the zone may still be a one-off header.
        var headerPenalty: Int { inEdgeZone && isSmall ? Score.edgeZone : 0 }
    }

    private(set) var pages: [[LineFacts]]
    /// Every normalized word on each page, for skipping pages that cannot hold a title.
    private var pageWords: [Set<String>] = []
    var pageCount: Int { pages.count }

    init(_ document: ExtractedDocument) {
        let body = document.bodyFontSize > 0 ? document.bodyFontSize : 11
        pages = document.pages.map { Layout.facts(for: $0, bodyFontSize: body) }
        markHeaders()
        markGaps(bodyFontSize: body)
        joinPairs()
        pageWords = pages.map { Set($0.flatMap(\.words)) }
    }

    private static func facts(for page: PageText, bodyFontSize body: Double) -> [LineFacts] {
        page.lines.enumerated().map { i, line in
            let normalized = TitleNormalizer.normalize(line.text)
            let large = line.fontSize >= body * Score.largeFontFactor
            let letters = line.text.filter(\.isLetter)
            let caps = letters.count >= 3 && letters.allSatisfy(\.isUppercase)
            let style = (large ? Score.largeFont : 0) + (line.isBold ? Score.bold : 0) + (caps ? Score.allCaps : 0)
            var space: Double?
            if i > 0, let top = line.bounds?.minY, let above = page.lines[i - 1].bounds?.maxY { space = top - above }
            return LineFacts(words: normalized.split(separator: " ").map(String.init), text: normalized,
                             isLabel: TitleNormalizer.isLabelOnly(line.text), style: style,
                             inEdgeZone: !large && isInEdgeZone(line, index: i, page: page),
                             isSmall: line.fontSize < body * Score.smallFontFactor,
                             isBarePageNumber: TOCLocator.isBarePageNumber(line.text.trimmingCharacters(in: .whitespaces)),
                             spaceAbove: space)
        }
    }

    private static func isInEdgeZone(_ line: LineRecord, index: Int, page: PageText) -> Bool {
        guard let b = line.bounds, page.height > 0 else { return index == 0 || index == page.lines.count - 1 }
        return b.maxY <= page.height * Score.edgeZoneShare || b.minY >= page.height * (1 - Score.edgeZoneShare)
    }

    /// Zone text found in the zone on several pages is a running header or footer; so is a bare page
    /// number there. Other zone lines (a heading near the top of a page with a small margin) are kept.
    private mutating func markHeaders() {
        var pagesByText: [String: Set<Int>] = [:]
        for (p, lines) in pages.enumerated() {
            for line in lines where line.inEdgeZone && !line.text.isEmpty { pagesByText[line.text, default: []].insert(p) }
        }
        for p in pages.indices {
            for i in pages[p].indices where pages[p][i].inEdgeZone {
                let repeated = (pagesByText[pages[p][i].text]?.count ?? 0) >= Score.minRepeatedPages
                pages[p][i].isHeader = repeated || pages[p][i].isBarePageNumber
            }
        }
    }

    private mutating func markGaps(bodyFontSize body: Double) {
        for p in pages.indices {
            for i in pages[p].indices where !pages[p][i].isHeader {
                let onlyHeadersAbove = pages[p][..<i].allSatisfy(\.isHeader)
                let wideSpace = (pages[p][i].spaceAbove ?? 0) >= body * Score.headingGapFactor
                pages[p][i].hasGapAbove = onlyHeadersAbove || wideSpace
            }
        }
    }

    private mutating func joinPairs() {
        for p in pages.indices {
            for i in pages[p].indices.dropLast() {
                // As normalizing the joined text would: a leading label line ("chapter 3", "12") is dropped.
                let (first, second) = (pages[p][i], pages[p][i + 1])
                var words = (first.isLabel ? [] : first.words) + second.words
                if words.isEmpty { words = first.words }
                pages[p][i].pairWords = words
                pages[p][i].pairText = words.joined(separator: " ")
            }
        }
    }

    // MARK: Candidates

    /// The highest-scoring candidate on `page` at or after `cursor` (earliest wins ties), or nil when no
    /// line matches the title at all. The score may be below the acceptance minimum.
    func bestCandidate(on page: Int, title: Title, after cursor: TextPosition, allowContained: Bool) -> Candidate? {
        guard page >= cursor.pageIndex, page < pages.count else { return nil }
        let lines = pages[page]
        let first = page == cursor.pageIndex ? cursor.lineIndex : 0
        guard first < lines.count, mayContain(title, onPage: page) else { return nil }
        var best: Candidate?
        for i in first..<lines.count {
            for count in 1...2 where i + count <= lines.count {
                guard let c = candidate(page: page, line: i, count: count, title: title),
                      allowContained || c.text != .contained,
                      c.score > best?.score ?? .min else { continue }
                best = c
            }
        }
        return best.map { extendOverLabel($0, first: first) }
    }

    private func mayContain(_ title: Title, onPage page: Int) -> Bool {
        guard !title.keyWords.isEmpty else { return true }
        let present = title.keyWords.lazy.filter { self.pageWords[page].contains($0) }.count
        return present * 2 >= title.keyWords.count
    }

    /// Scores lines `line ..< line + count` of `page` as one heading; nil for a running header.
    private func candidate(page: Int, line: Int, count: Int, title: Title) -> Candidate? {
        let head = pages[page][line]
        guard let text = count == 1 ? head.text : head.pairText,
              let normalizedWords = count == 1 ? head.words : head.pairWords,
              let match = TextMatch.of(normalizedWords, candidateText: text, title: title) else { return nil }
        let parts = pages[page][line..<(line + count)]
        guard !parts.contains(where: \.isHeader) else { return nil }
        let style = parts.map(\.style).min()!
        let looksLikeHeading = style >= Score.bold || head.hasGapAbove
        let isShort = normalizedWords.count <= Score.maxHeadingWords
        let signs = style + (head.hasGapAbove ? Score.gapAbove : 0) + (isShort ? Score.short : 0)
        let penalty = parts.map(\.headerPenalty).min()! + (looksLikeHeading ? 0 : Score.noHeadingSign)
        return Candidate(position: TextPosition(pageIndex: page, lineIndex: line), headingLines: count,
                         score: match.points + signs + penalty, text: match, looksLikeHeading: looksLikeHeading)
    }

    /// A single-line match next to a "CHAPTER 3"-style label line takes the label in: the label above
    /// becomes the start, or (when the match is the label itself) the styled title below joins it.
    private func extendOverLabel(_ c: Candidate, first: Int) -> Candidate {
        guard c.headingLines == 1 else { return c }
        let lines = pages[c.position.pageIndex]
        let i = c.position.lineIndex
        var result = c
        if i - 1 >= first, lines[i - 1].isLabel, lines[i - 1].style >= Score.bold, !lines[i - 1].isHeader {
            result.position.lineIndex = i - 1
            result.headingLines = 2
        } else if lines[i].isLabel, i + 1 < lines.count, !lines[i + 1].isLabel, lines[i + 1].style >= Score.bold,
                  lines[i + 1].words.count <= Score.maxHeadingWords {
            result.headingLines = 2
        }
        return result
    }

    // MARK: Fallback

    /// First line of `page` (at or after `cursor`) that is not a running header, footer or page number.
    func line(_ page: Int, _ index: Int) -> LineFacts? {
        pages.indices.contains(page) && pages[page].indices.contains(index) ? pages[page][index] : nil
    }

    func firstContentLine(on page: Int, from cursor: TextPosition) -> TextPosition? {
        guard page >= cursor.pageIndex, page < pages.count else { return nil }
        let first = page == cursor.pageIndex ? cursor.lineIndex : 0
        guard let i = pages[page].indices.first(where: { $0 >= first && !pages[page][$0].isHeader }) else {
            return nil
        }
        return TextPosition(pageIndex: page, lineIndex: i)
    }
}
