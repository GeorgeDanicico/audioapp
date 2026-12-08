import Foundation

// Shared types for Milestone 1.2 (chapter detection). Reuses `ChapterKind` from Library/Models.swift.

/// A place in the book: a line on a page (both zero-based, as in `LineRecord`).
public struct TextPosition: Codable, Sendable, Hashable, Comparable {
    public var pageIndex: Int
    public var lineIndex: Int

    public init(pageIndex: Int, lineIndex: Int) {
        self.pageIndex = pageIndex; self.lineIndex = lineIndex
    }

    public static func < (a: TextPosition, b: TextPosition) -> Bool {
        (a.pageIndex, a.lineIndex) < (b.pageIndex, b.lineIndex)
    }
}

/// How sure we are that a chapter start is where we say it is.
public enum MatchQuality: String, Codable, Sendable, CaseIterable {
    /// The heading was found as an exact line.
    case exact
    /// The heading was found with a close but not identical text. Also used for a bookmark start whose
    /// heading text could not be confirmed (drawn as an image, damaged by extraction): the position comes
    /// from the bookmark, so it is not a guess.
    case fuzzy
    /// The heading was not found; the position is a guess (for example the top of the expected page).
    case estimated
}

/// Which strategy produced the chapter list.
public enum DetectionMethod: String, Codable, Sendable, CaseIterable {
    /// The PDF's bookmarks (`OutlineStrategy`).
    case outline
    case tableOfContents
    case fixedChunks
}

/// One chapter (or section) of the book: the lines in `[start, end)`.
public struct DetectedChapter: Codable, Sendable, Hashable {
    public var title: String
    /// The title as printed in the table of contents, when it differs from `title`.
    public var tocLabel: String?
    public var kind: ChapterKind
    /// First line of the chapter (its heading line).
    public var start: TextPosition
    /// Exclusive end: the next chapter's start, or one past the last line of the book.
    public var end: TextPosition
    /// How many lines at the start belong to the heading (for example "CHAPTER 3" plus the title = 2).
    public var headingLines: Int
    public var match: MatchQuality
    /// First ~80 characters after the heading.
    public var preview: String
    public var wordCount: Int
    public var estimatedSeconds: Double

    public init(title: String, tocLabel: String? = nil, kind: ChapterKind = .body,
                start: TextPosition, end: TextPosition, headingLines: Int = 1,
                match: MatchQuality, preview: String = "", wordCount: Int = 0,
                estimatedSeconds: Double = 0) {
        self.title = title; self.tocLabel = tocLabel; self.kind = kind
        self.start = start; self.end = end; self.headingLines = headingLines
        self.match = match; self.preview = preview
        self.wordCount = wordCount; self.estimatedSeconds = estimatedSeconds
    }

    /// Zero-based, inclusive: the last page that holds a line of the chapter.
    public var endPage: Int { TextPosition.lastPage(start: start, end: end) }
}

extension TextPosition {
    /// Zero-based, inclusive last page of the lines in `[start, end)`. When `end` is the top of a page, that page
    /// belongs to what follows. Never less than `start`'s page.
    static func lastPage(start: TextPosition, end: TextPosition) -> Int {
        max(start.pageIndex, end.lineIndex == 0 ? end.pageIndex - 1 : end.pageIndex)
    }
}

/// What `ChapterDetector.detect` returns.
public struct DetectionResult: Codable, Sendable, Hashable {
    public var chapters: [DetectedChapter]
    public var method: DetectionMethod
    /// Zero-based pages of the printed table of contents, if one was used.
    public var tocPages: [Int]
    /// PDF page index minus printed page number, if learned.
    public var pageOffset: Int?
    public var warnings: [String]

    public init(chapters: [DetectedChapter], method: DetectionMethod, tocPages: [Int] = [],
                pageOffset: Int? = nil, warnings: [String] = []) {
        self.chapters = chapters; self.method = method; self.tocPages = tocPages
        self.pageOffset = pageOffset; self.warnings = warnings
    }
}

/// A chapter start found by a strategy, before ranges are built.
public struct ChapterStart: Codable, Sendable, Hashable {
    public var title: String
    public var tocLabel: String?
    public var position: TextPosition
    public var headingLines: Int
    public var match: MatchQuality

    public init(title: String, tocLabel: String? = nil, position: TextPosition,
                headingLines: Int = 1, match: MatchQuality) {
        self.title = title; self.tocLabel = tocLabel; self.position = position
        self.headingLines = headingLines; self.match = match
    }
}

/// What a strategy returns: ordered chapter starts plus how they were found.
public struct StrategyResult: Codable, Sendable, Hashable {
    /// Ordered by position.
    public var starts: [ChapterStart]
    public var method: DetectionMethod
    public var tocPages: [Int]
    public var pageOffset: Int?
    public var warnings: [String]

    public init(starts: [ChapterStart], method: DetectionMethod, tocPages: [Int] = [],
                pageOffset: Int? = nil, warnings: [String] = []) {
        self.starts = starts; self.method = method; self.tocPages = tocPages
        self.pageOffset = pageOffset; self.warnings = warnings
    }
}

/// One way of finding chapter starts. Return nil when the strategy does not apply to the book.
public protocol ChapterStrategy: Sendable {
    func findStarts(in document: ExtractedDocument) -> StrategyResult?
}

/// What cleanup needs to know about one chapter: its lines `[start, end)` and how many of them are heading.
public struct ChapterRange: Codable, Sendable, Hashable {
    public var chapterID: UUID
    public var start: TextPosition
    /// Exclusive.
    public var end: TextPosition
    public var headingLines: Int

    public init(chapterID: UUID, start: TextPosition, end: TextPosition, headingLines: Int) {
        self.chapterID = chapterID; self.start = start; self.end = end; self.headingLines = headingLines
    }
}
