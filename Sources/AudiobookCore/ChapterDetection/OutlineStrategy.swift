import Foundation

/// Finds chapters from the PDF's bookmarks (`ExtractedDocument.outline`).
///
/// Bookmarks are tried before the printed contents (see `ChapterDetector.default`): when a PDF has a sane
/// outline, its destinations say exactly where each section starts, even when the heading is drawn as an
/// image or damaged by text extraction (ligatures, glyphs without text), which the contents strategy cannot
/// get past because it must find each title in the text.
///
/// Returns nil (so the next strategy runs) when the document has no outline, or the outline does not look
/// like a chapter list:
/// - fewer than `minEntries` bookmarks with a page, or fewer than one per `maxPagesPerEntry` pages (too coarse);
/// - more than a quarter of them out of page order;
/// - mostly generic titles ("Page 12", "Bookmark 3", "Section 4", "12") as some converters write (titles
///   that cannot be found in the text are fine: they may be drawn as images);
/// - fewer than half of the kept bookmarks own any text (see below).
///
/// Levels: the same policy as `TOCStrategy.keptRanks` (pages are the destination pages), plus: rank 1 is also
/// kept when most rank-1 bookmarks are titled like chapters or parts ("Book One", "Chapter 3", "2. Title"),
/// since a bookmark tree's second level usually holds the chapters of a part.
///
/// Position of a bookmark:
/// - On its page, the first non-header line whose bottom is below the destination's y (top of the page
///   when the destination has no y).
/// - Nothing there (a blank page, as before a part page, or a full-page title image): the first line of the
///   next page, when that page is not past the next bookmark's page. Otherwise the bookmark is skipped with
///   a warning (a cover or title page drawn as an image: its pages fall into "Front matter").
/// - Two bookmarks at the same position: the later one wins (the earlier one has no text of its own).
/// - A bookmark landing on the printed contents pages (`TOCLocator`) is skipped unless it is titled
///   "Contents": a chapter cannot start there, so such bookmarks point at the contents lines themselves.
/// - Heading: the title is looked for from that line (`TitleMatcher`'s scoring, within the first few lines
///   when the position came from a y or a skipped blank page; anywhere on the page otherwise, which finds a
///   chapter starting mid-page). Found: `headingLines` covers it and match is its quality. Not found: the
///   large-font lines at the start count as heading lines (a heading whose text was lost), match `.fuzzy`.
public struct OutlineStrategy: ChapterStrategy {
    public static let minEntries = 3
    public static let maxPagesPerEntry = 60
    /// With a known y, the heading must start within this many lines of the destination line.
    static let headingWindow = 4
    /// At most this many large-font lines are taken as an unconfirmed heading.
    static let maxUnconfirmedHeadingLines = 3

    public init() {}

    public func findStarts(in document: ExtractedDocument) -> StrategyResult? {
        findStarts(in: document, layout: { Layout(document) })
    }

    /// `layout` builds the document's `Layout` on demand (the detector shares one between strategies).
    func findStarts(in document: ExtractedDocument, layout makeLayout: () -> Layout) -> StrategyResult? {
        guard let outline = document.outline, !document.pages.isEmpty else { return nil }
        let pageCount = document.pages.count
        var warnings: [String] = []

        // Bookmarks with a title and a page in the book, in page order.
        var usable: [OutlineEntry] = []
        var outOfOrder = 0
        for e in outline {
            guard let p = e.pageIndex, p >= 0, p < pageCount,
                  e.title.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if let last = usable.last?.pageIndex, p < last { outOfOrder += 1; continue }
            usable.append(e)
        }
        guard usable.count >= Self.minEntries, outOfOrder * 4 <= usable.count + outOfOrder else { return nil }
        guard usable.filter({ Self.isPageLabel($0.title) }).count * 2 <= usable.count else { return nil }
        if outOfOrder > 0 { warnings.append("\(outOfOrder) bookmarks out of page order were ignored.") }

        // Levels.
        let asEntries = usable.map { TOCEntry(title: $0.title, printedPage: $0.pageIndex, level: $0.level) }
        let ranks = TOCStrategy.ranks(asEntries)
        var keptRanks = Self.keptRanks(asEntries)
        let keptCount = TOCStrategy.keptCount(ranks, keptRanks)
        if keptCount < 2 || keptCount * 7 < usable.count { keptRanks = Set(ranks) }
        let kept = zip(usable, ranks).filter { keptRanks.contains($0.1) }.map(\.0)
        if kept.count < usable.count {
            warnings.append("\(usable.count - kept.count) deeper bookmarks were not used as chapter starts.")
        }
        guard kept.count >= max(Self.minEntries, pageCount / Self.maxPagesPerEntry) else { return nil }

        // Positions.
        let layout = makeLayout()
        let contentsPages = Set(TOCLocator().locate(in: document) ?? [])
        var starts: [ChapterStart] = []
        for (i, e) in kept.enumerated() {
            let nextPage = i + 1 < kept.count ? kept[i + 1].pageIndex! : pageCount
            guard let s = resolve(e, nextPage: nextPage, document: document, layout: layout) else {
                warnings.append("Bookmark “\(e.title)” points at a page without text; skipped.")
                continue
            }
            if contentsPages.contains(s.position.pageIndex), !TOCLocator.isContentsHeading(e.title) {
                warnings.append("Bookmark “\(e.title)” points into the table of contents; skipped.")
                continue
            }
            if let last = starts.last, s.position <= last.position {
                if s.position == last.position {
                    warnings.append("Bookmark “\(last.title)” has no text of its own; “\(s.title)” starts there.")
                    starts.removeLast()
                } else {
                    warnings.append("Bookmark “\(s.title)” lies before the previous one; skipped.")
                    continue
                }
            }
            starts.append(s)
        }
        guard starts.count >= 2, starts.count * 2 >= kept.count else { return nil }
        return StrategyResult(starts: starts, method: .outline, warnings: warnings)
    }

    /// `TOCStrategy.keptRanks`, plus rank 1 when most rank-1 entries are titled like chapters or parts.
    static func keptRanks(_ entries: [TOCEntry]) -> Set<Int> {
        let base = TOCStrategy.keptRanks(entries)
        guard !base.contains(1) else { return base }
        let ranks = TOCStrategy.ranks(entries)
        let second = zip(entries, ranks).filter { $0.1 == 1 }.map(\.0.title)
        let chapterLike = second.filter { TOCStrategy.looksLikeChapterTitle($0) || TOCStrategy.isPartTitle($0) }.count
        return second.count >= 2 && chapterLike * 2 > second.count ? [0, 1] : base
    }

    /// Generic labels some converters write: a number alone ("12", "xii") or after a generic word
    /// ("Page 12", "p. 12", "Bookmark 10", "Section 3", "Untitled 2"). "Chapter 3" is not one: it names a chapter.
    static func isPageLabel(_ title: String) -> Bool {
        title.range(of: #"^\s*((page|p\.?|pg\.?|bookmark|section|untitled|item|outline item|slide)\s*)?(\d{1,4}|[ivxlcdm]{1,8})\s*$"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Position

    private func resolve(_ e: OutlineEntry, nextPage: Int, document: ExtractedDocument,
                         layout: Layout) -> ChapterStart? {
        var page = e.pageIndex!
        var line = firstLine(on: page, below: e.top, document: document, layout: layout)
        var exactSpot = e.top != nil
        if line == nil {
            let next = page + 1
            guard next < document.pages.count, next <= nextPage,
                  let l = firstLine(on: next, below: nil, document: document, layout: layout) else { return nil }
            page = next; line = l; exactSpot = true
        }
        let first = line!
        let cursor = TextPosition(pageIndex: page, lineIndex: first)

        if let c = layout.bestCandidate(on: page, title: Title(e.title), after: cursor, allowContained: false),
           c.score >= Score.minimumToAccept {
            if !exactSpot {
                return ChapterStart(title: e.title, position: c.position, headingLines: c.headingLines, match: c.quality)
            }
            if c.position.lineIndex - first <= Self.headingWindow {
                // Lines between the destination and the heading belong to this section's heading.
                return ChapterStart(title: e.title, position: cursor,
                                    headingLines: c.position.lineIndex - first + c.headingLines, match: c.quality)
            }
        }
        var heading = 0
        while heading < Self.maxUnconfirmedHeadingLines,
              let facts = layout.line(page, first + heading), !facts.isHeader, facts.style >= Score.largeFont {
            heading += 1
        }
        return ChapterStart(title: e.title, position: cursor, headingLines: heading, match: .fuzzy)
    }

    /// First non-header line of `page` whose bottom lies below `top` (+1 pt), or the first non-header line
    /// when `top` is nil or a line has no bounds; nil when there is none.
    private func firstLine(on page: Int, below top: Double?, document: ExtractedDocument, layout: Layout) -> Int? {
        let lines = document.pages[page].lines
        return lines.indices.first { i in
            guard let facts = layout.line(page, i), !facts.isHeader else { return false }
            guard let top, let bounds = lines[i].bounds else { return true }
            return Double(bounds.maxY) > top + 1
        }
    }
}
