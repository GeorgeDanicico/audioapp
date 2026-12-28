import Foundation

// Shared types for Milestone 1.3 (text cleanup). See docs/MILESTONE-1.3-PLAN.md.

/// What `LayoutProfiler` measured about a book. Saved per book so chapters clean without re-profiling.
public struct BookLayout: Codable, Sendable, Hashable {
    /// Body text size in points (`ExtractedDocument.bodyFontSize`).
    public var bodyFontSize: Double
    /// Median left edge of body lines, in points.
    public var columnLeft: Double
    /// 90th-percentile width of body lines, in points.
    public var columnWidth: Double
    /// Median gap between consecutive body lines on a page, in points.
    public var linePitch: Double
    /// Fraction of the page height (from the top) that counts as the header zone.
    public var topZone: Double
    /// Fraction of the page height (from the bottom) that counts as the footer zone.
    public var bottomZone: Double
    /// Normalized texts of lines that repeat in the zones across pages (running heads).
    public var runningHeadKeys: [String]
    public var pageCount: Int
    /// Normalized headings found outside the zones (sorted), so cleaning need not scan the book per chapter.
    /// Nil in layouts saved before it existed (and in hand-built ones): the filter then scans itself.
    public var headingKeys: [String]?

    public init(bodyFontSize: Double, columnLeft: Double = 0, columnWidth: Double = 0, linePitch: Double = 0,
                topZone: Double = 0.09, bottomZone: Double = 0.09,
                runningHeadKeys: [String] = [], pageCount: Int = 0, headingKeys: [String]? = nil) {
        self.bodyFontSize = bodyFontSize; self.columnLeft = columnLeft; self.columnWidth = columnWidth
        self.linePitch = linePitch; self.topZone = topZone; self.bottomZone = bottomZone
        self.runningHeadKeys = runningHeadKeys; self.pageCount = pageCount
        self.headingKeys = headingKeys
    }
}

public enum RemovalReason: String, Codable, Sendable, Hashable, CaseIterable {
    case pageNumber, runningHeader, runningFooter, footnote
    /// A line of a code listing.
    case code
    /// A line with only symbols, such as "}" or "***".
    case symbols
}

/// A line a filter dropped, kept so a wrong removal can be traced.
public struct RemovedLine: Codable, Sendable, Hashable {
    public var position: TextPosition
    public var text: String
    public var reason: RemovalReason

    public init(position: TextPosition, text: String, reason: RemovalReason) {
        self.position = position; self.text = text; self.reason = reason
    }
}

/// Counts for the review screen. All zero by default, also when missing from a saved file.
public struct CleanupStats: Codable, Sendable, Hashable {
    public var headersRemoved = 0
    public var footersRemoved = 0
    public var pageNumbersRemoved = 0
    public var footnoteLinesRemoved = 0
    public var codeLinesRemoved = 0
    public var symbolLinesRemoved = 0
    public var markersRemoved = 0
    public var hyphensJoined = 0
    public var hyphensKept = 0
    public var charactersFixed = 0
    public var paragraphs = 0
    public var sentences = 0
    public var chunks = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        headersRemoved = try count(.headersRemoved)
        footersRemoved = try count(.footersRemoved)
        pageNumbersRemoved = try count(.pageNumbersRemoved)
        footnoteLinesRemoved = try count(.footnoteLinesRemoved)
        codeLinesRemoved = try count(.codeLinesRemoved)
        symbolLinesRemoved = try count(.symbolLinesRemoved)
        markersRemoved = try count(.markersRemoved)
        hyphensJoined = try count(.hyphensJoined)
        hyphensKept = try count(.hyphensKept)
        charactersFixed = try count(.charactersFixed)
        paragraphs = try count(.paragraphs)
        sentences = try count(.sentences)
        chunks = try count(.chunks)
    }

    /// One line for the review screen, for example "removed 14 headers, joined 9 hyphenations".
    public var summary: String {
        var parts: [String] = []
        func add(_ n: Int, _ one: String, _ many: String, verb: String) {
            if n > 0 { parts.append("\(verb) \(n) \(n == 1 ? one : many)") }
        }
        add(headersRemoved, "header", "headers", verb: "removed")
        add(footersRemoved, "footer", "footers", verb: "removed")
        add(pageNumbersRemoved, "page number", "page numbers", verb: "removed")
        add(footnoteLinesRemoved, "footnote line", "footnote lines", verb: "removed")
        add(codeLinesRemoved, "code line", "code lines", verb: "removed")
        add(symbolLinesRemoved, "symbol line", "symbol lines", verb: "removed")
        add(markersRemoved, "footnote marker", "footnote markers", verb: "removed")
        add(hyphensJoined, "hyphenation", "hyphenations", verb: "joined")
        add(hyphensKept, "hyphen", "hyphens", verb: "kept")
        add(charactersFixed, "character", "characters", verb: "fixed")
        if parts.isEmpty { parts.append("nothing to clean") }
        return parts.joined(separator: ", ") + " (\(paragraphs) paragraphs, \(sentences) sentences)"
    }
}

public struct Sentence: Codable, Sendable, Hashable {
    /// Chapter-wide index, from 0, in reading order.
    public var index: Int
    public var text: String
    /// Pieces of the sentence short enough to speak in one go (one chunk when the sentence is short).
    public var chunks: [String]

    public init(index: Int, text: String, chunks: [String]) {
        self.index = index; self.text = text; self.chunks = chunks
    }
}

public struct CleanedParagraph: Codable, Sendable, Hashable {
    public var text: String
    public var sentences: [Sentence]
    public var isHeading: Bool
    public var startsAfterHeading: Bool

    public init(text: String, sentences: [Sentence], isHeading: Bool = false, startsAfterHeading: Bool = false) {
        self.text = text; self.sentences = sentences
        self.isHeading = isHeading; self.startsAfterHeading = startsAfterHeading
    }
}

/// Output of `TextCleaner.clean` (version 2).
public struct CleanedChapter: Codable, Sendable, Hashable {
    public var chapterID: UUID
    public var title: String
    public var paragraphs: [CleanedParagraph]
    public var stats: CleanupStats
    public var warnings: [String]
    /// Every line the filters dropped, with its reason (for the review screen). Empty in files saved before it existed.
    public var removed: [RemovedLine]

    public init(chapterID: UUID, title: String, paragraphs: [CleanedParagraph],
                stats: CleanupStats = CleanupStats(), warnings: [String] = [], removed: [RemovedLine] = []) {
        self.chapterID = chapterID; self.title = title; self.paragraphs = paragraphs
        self.stats = stats; self.warnings = warnings; self.removed = removed
    }

    private enum CodingKeys: String, CodingKey { case chapterID, title, paragraphs, stats, warnings, removed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chapterID = try c.decode(UUID.self, forKey: .chapterID)
        title = try c.decode(String.self, forKey: .title)
        paragraphs = try c.decode([CleanedParagraph].self, forKey: .paragraphs)
        stats = try c.decodeIfPresent(CleanupStats.self, forKey: .stats) ?? CleanupStats()
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        removed = try c.decodeIfPresent([RemovedLine].self, forKey: .removed) ?? []
    }

    /// All paragraph texts joined by a space.
    public var text: String { paragraphs.map(\.text).joined(separator: " ") }
}

/// A paragraph between `ParagraphBuilder` and `SentenceSplitter`.
public struct DraftParagraph: Sendable, Hashable {
    public var text: String
    /// The paragraph's source lines in reading order (across page breaks), as `ParagraphBuilder` found them.
    /// `HyphenJoiner` needs the line ends to see words hyphenated there; it rebuilds `text` from them.
    /// Empty when the paragraph did not come from lines (then `text` is used as is).
    public var lines: [String]
    public var isHeading: Bool
    public var startsAfterHeading: Bool

    public init(text: String, lines: [String] = [], isHeading: Bool = false, startsAfterHeading: Bool = false) {
        self.text = text; self.lines = lines; self.isHeading = isHeading; self.startsAfterHeading = startsAfterHeading
    }
}

/// What a line filter returns: the lines it kept and the ones it dropped.
public struct LineFilterResult: Sendable {
    public var lines: [LineRecord]
    public var removed: [RemovedLine]
    public var warnings: [String]

    public init(lines: [LineRecord], removed: [RemovedLine] = [], warnings: [String] = []) {
        self.lines = lines; self.removed = removed; self.warnings = warnings
    }
}
