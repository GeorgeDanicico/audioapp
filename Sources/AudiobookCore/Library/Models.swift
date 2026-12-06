import Foundation

// NOTE: SwiftData's @Model macro plugin is not available with Command Line Tools
// only, so persistence uses plain Codable structs behind `LibraryStore`.
// When building with full Xcode these can be swapped for @Model classes.

public enum ChapterKind: String, Codable, Sendable, CaseIterable {
    case front, body, back
}

public enum RenderState: String, Codable, Sendable, CaseIterable {
    case pending, rendering, rendered, failed
}

public struct Chapter: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var order: Int
    public var title: String
    /// First line of the chapter (its heading line), zero-based page and line.
    public var start: TextPosition
    /// Exclusive end: the next chapter's start, or one past the last line of the book.
    public var end: TextPosition
    /// How many lines at the start belong to the heading; cleanup drops exactly these.
    public var headingLines: Int
    public var isIncluded: Bool
    public var kindRaw: String
    public var renderStateRaw: String
    public var audioFileName: String?
    public var duration: TimeInterval
    public var voiceIdentifier: String?

    /// Zero-based page of the first line (same meaning as before: UI shows `startPage + 1`).
    public var startPage: Int { start.pageIndex }
    /// Zero-based, inclusive: the last page that holds a line of the chapter. When `end` is the top of a page,
    /// that page belongs to the next chapter. Never less than `startPage`.
    public var endPage: Int {
        max(start.pageIndex, end.lineIndex == 0 ? end.pageIndex - 1 : end.pageIndex)
    }

    public var kind: ChapterKind {
        get { ChapterKind(rawValue: kindRaw) ?? .body }
        set { kindRaw = newValue.rawValue }
    }
    public var renderState: RenderState {
        get { RenderState(rawValue: renderStateRaw) ?? .pending }
        set { renderStateRaw = newValue.rawValue }
    }

    public init(id: UUID = UUID(), order: Int, title: String, start: TextPosition, end: TextPosition,
                headingLines: Int = 0,
                isIncluded: Bool = true, kind: ChapterKind = .body,
                renderState: RenderState = .pending, audioFileName: String? = nil,
                duration: TimeInterval = 0, voiceIdentifier: String? = nil) {
        self.id = id; self.order = order; self.title = title
        self.start = start; self.end = end; self.headingLines = headingLines
        self.isIncluded = isIncluded
        self.kindRaw = kind.rawValue; self.renderStateRaw = renderState.rawValue
        self.audioFileName = audioFileName; self.duration = duration
        self.voiceIdentifier = voiceIdentifier
    }

    /// Whole-page chapter: `startPage...endPage` (zero-based, inclusive), so `end` is the top of the page after.
    public init(id: UUID = UUID(), order: Int, title: String, startPage: Int, endPage: Int,
                isIncluded: Bool = true, kind: ChapterKind = .body,
                renderState: RenderState = .pending, audioFileName: String? = nil,
                duration: TimeInterval = 0, voiceIdentifier: String? = nil) {
        self.init(id: id, order: order, title: title,
                  start: TextPosition(pageIndex: startPage, lineIndex: 0),
                  end: TextPosition(pageIndex: endPage + 1, lineIndex: 0), headingLines: 0,
                  isIncluded: isIncluded, kind: kind, renderState: renderState,
                  audioFileName: audioFileName, duration: duration, voiceIdentifier: voiceIdentifier)
    }

    /// Builds a chapter from detection output. Front and back matter start excluded
    /// (`KindClassifier.isExcludedByDefault`).
    public init(order: Int, detected: DetectedChapter, id: UUID = UUID()) {
        self.init(id: id, order: order, title: detected.title, start: detected.start, end: detected.end,
                  headingLines: detected.headingLines,
                  isIncluded: !KindClassifier.isExcludedByDefault(detected.kind), kind: detected.kind)
    }

    /// The range cleanup works on.
    public var range: ChapterRange {
        ChapterRange(chapterID: id, start: start, end: end, headingLines: headingLines)
    }

    // MARK: Codable (new fields, with a fallback to the old page-only shape)

    private enum CodingKeys: String, CodingKey {
        case id, order, title, start, end, headingLines, startPage, endPage, isIncluded, kindRaw,
             renderStateRaw, audioFileName, duration, voiceIdentifier
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        order = try c.decode(Int.self, forKey: .order)
        title = try c.decode(String.self, forKey: .title)
        if let s = try c.decodeIfPresent(TextPosition.self, forKey: .start),
           let e = try c.decodeIfPresent(TextPosition.self, forKey: .end) {
            start = s; end = e
            headingLines = try c.decodeIfPresent(Int.self, forKey: .headingLines) ?? 0
        } else {
            // Old files: whole pages, zero-based, endPage inclusive.
            let sp = try c.decode(Int.self, forKey: .startPage)
            let ep = try c.decode(Int.self, forKey: .endPage)
            start = TextPosition(pageIndex: sp, lineIndex: 0)
            end = TextPosition(pageIndex: ep + 1, lineIndex: 0)
            headingLines = 0
        }
        isIncluded = try c.decode(Bool.self, forKey: .isIncluded)
        kindRaw = try c.decode(String.self, forKey: .kindRaw)
        renderStateRaw = try c.decode(String.self, forKey: .renderStateRaw)
        audioFileName = try c.decodeIfPresent(String.self, forKey: .audioFileName)
        duration = try c.decode(TimeInterval.self, forKey: .duration)
        voiceIdentifier = try c.decodeIfPresent(String.self, forKey: .voiceIdentifier)
    }

    /// Writes the new fields, plus `startPage`/`endPage` so an older build can still read the file.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(order, forKey: .order)
        try c.encode(title, forKey: .title)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(headingLines, forKey: .headingLines)
        try c.encode(startPage, forKey: .startPage)
        try c.encode(endPage, forKey: .endPage)
        try c.encode(isIncluded, forKey: .isIncluded)
        try c.encode(kindRaw, forKey: .kindRaw)
        try c.encode(renderStateRaw, forKey: .renderStateRaw)
        try c.encodeIfPresent(audioFileName, forKey: .audioFileName)
        try c.encode(duration, forKey: .duration)
        try c.encodeIfPresent(voiceIdentifier, forKey: .voiceIdentifier)
    }
}

public struct Book: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var coverImageData: Data?
    public var voiceIdentifier: String?
    public var importedAt: Date
    public var lastPlayedAt: Date?
    public var chapterID: UUID?
    public var sentenceIndex: Int
    public var secondsIntoSentence: Double
    /// Owned chapters (cascade: deleting a book deletes its chapters).
    public var chapters: [Chapter]

    public init(id: UUID = UUID(), title: String, author: String = "", coverImageData: Data? = nil,
                voiceIdentifier: String? = nil, importedAt: Date = Date(), lastPlayedAt: Date? = nil,
                chapterID: UUID? = nil, sentenceIndex: Int = 0, secondsIntoSentence: Double = 0,
                chapters: [Chapter] = []) {
        self.id = id; self.title = title; self.author = author
        self.coverImageData = coverImageData; self.voiceIdentifier = voiceIdentifier
        self.importedAt = importedAt; self.lastPlayedAt = lastPlayedAt
        self.chapterID = chapterID; self.sentenceIndex = sentenceIndex
        self.secondsIntoSentence = secondsIntoSentence; self.chapters = chapters
    }
}
