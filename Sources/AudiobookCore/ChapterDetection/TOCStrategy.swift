import Foundation

/// Finds chapters from the book's printed table of contents: locate the contents pages, parse them into
/// entries, then find each entry's heading in the body (`TitleMatcher`).
///
/// Returns nil (so the next strategy, fixed chunks, runs) when:
/// - no contents page is found,
/// - the parser yields no entries, or
/// - fewer than half of the entries that would become chapters were actually found. `.estimated` starts
///   (heading not found, top of the expected page used) and skipped entries (no start at all) both count as
///   NOT found. Exactly half is enough.
///
/// Levels: `TitleMatcher` matches every entry (so the cursor stays correct), then only some levels
/// become chapter starts. Entry levels are ranked (the leftmost indent is rank 0, the next rank 1, ...).
/// - Normally only rank 0 is kept: deeper entries are sections inside a chapter.
/// - When the book is organised in parts (some rank-0 entry titled "Part ..." / "Book ..." / "Section ..."
///   has rank-1 entries under it), ranks 0 and 1 are kept: the parts become heading-only sections that
///   `RangeBuilder` merges into the next chapter, and the chapters under them stay separate. Ranks 2+ are dropped.
///
/// The same rule keeps rank 1 when it clearly holds the chapters (paged, more numerous than rank 0, median
/// page gap >= 5, and rank 0 is few (<= 8, or under a third of rank 1) or rank 1 is titled like chapters) even without Part titles, for example "I. The Call" parts. If fewer than 2 entries (or under a
/// seventh of all entries) would be kept, every rank is kept instead. A warning says when entries were dropped.
///
/// Warnings from the matcher are passed through (plus the one above); `tocPages`, `pageOffset` come from locator and matcher.
public struct TOCStrategy: ChapterStrategy {
    public var locator: TOCLocator
    public var matcher: TitleMatcher
    /// Share of the kept entries that must be found (not estimated, not skipped).
    public var minimumMatchedShare = 0.5

    public init(locator: TOCLocator = TOCLocator(), matcher: TitleMatcher = TitleMatcher()) {
        self.locator = locator; self.matcher = matcher
    }

    public func findStarts(in document: ExtractedDocument) -> StrategyResult? {
        findStarts(in: document, layout: { Layout(document) })
    }

    /// `layout` builds the document's `Layout` on demand (the detector shares one between strategies).
    func findStarts(in document: ExtractedDocument, layout: () -> Layout) -> StrategyResult? {
        guard let tocPages = locator.locate(in: document) else { return nil }
        let entries = TOCParser.parse(document: document, tocPages: tocPages)
        guard !entries.isEmpty else { return nil }
        let matched = matcher.match(entries: entries, in: document, tocPages: tocPages, layout: layout())

        // Starts are paired with their entries by the index the matcher recorded.
        let ranks = Self.ranks(entries)
        var keptRanks = Self.keptRanks(entries)
        var warnings = matched.warnings
        // Sanity: a policy that leaves almost nothing (one giant "part", or a few parts among many
        // entries) probably misread the levels, so every level is kept instead.
        if Self.keptCount(ranks, keptRanks) < 2 || Self.keptCount(ranks, keptRanks) * 7 < entries.count {
            keptRanks = Set(ranks)
        }
        let keptEntryCount = Self.keptCount(ranks, keptRanks)
        let dropped = entries.count - keptEntryCount
        if dropped > 0 {
            warnings.append("\(dropped) deeper table-of-contents entries were not used as chapter starts.")
        }
        let kept = zip(matched.starts, matched.entryIndices).filter { keptRanks.contains(ranks[$0.1]) }.map(\.0)

        let found = kept.filter { $0.match != .estimated }.count
        guard keptEntryCount > 0, Double(found) >= minimumMatchedShare * Double(keptEntryCount) else { return nil }
        return StrategyResult(starts: kept, method: .tableOfContents, tocPages: tocPages,
                              pageOffset: matched.pageOffset, warnings: warnings)
    }

    /// Rank (0 = leftmost level) of every entry.
    static func ranks(_ entries: [TOCEntry]) -> [Int] {
        let levels = Array(Set(entries.map(\.level))).sorted()
        return entries.map { levels.firstIndex(of: $0.level) ?? 0 }
    }

    static func keptCount(_ ranks: [Int], _ kept: Set<Int>) -> Int { ranks.filter(kept.contains).count }

    /// Ranks that become chapter starts: `[0]`, or `[0, 1]` when rank 1 holds the chapters:
    /// - a rank-0 "Part ..." / "Book ..." / "Section ..." title is directly followed by a rank-1 entry, or
    /// - the rank-1 entries have page numbers, outnumber the rank-0 entries, and are spread like chapters
    ///   (median gap between consecutive paged rank-1 entries of at least `chapterPageGap` pages; sections
    ///   inside a chapter are 1-3 pages apart).
    static func keptRanks(_ entries: [TOCEntry]) -> Set<Int> {
        let ranks = ranks(entries)
        for (i, entry) in entries.enumerated() where ranks[i] == 0 && isPartTitle(entry.title) {
            if i + 1 < entries.count, ranks[i + 1] == 1 { return [0, 1] }
        }
        let top = ranks.filter { $0 == 0 }.count
        let second = zip(entries, ranks).filter { $0.1 == 1 }.map(\.0)
        let pages = second.compactMap(\.printedPage)
        if pages.count >= 2, pages.count > top {
            let gaps = zip(pages, pages.dropFirst()).map { abs($1 - $0) }.sorted()
            // Rank 0 must be few (a handful of parts) or rank 1 must be titled like chapters; otherwise
            // rank 1 is sections spread over long chapters.
            let fewParents = top <= 8 || top * 3 < second.count
            let chapterTitles = second.filter { looksLikeChapterTitle($0.title) }.count * 2 > second.count
            if gaps[gaps.count / 2] >= chapterPageGap, fewParents || chapterTitles { return [0, 1] }
        }
        return [0]
    }

    static let chapterPageGap = 5

    /// "Chapter 3", "3. Title", "3 Title", "Three", "IV. Title", "Chapter One ...".
    static func looksLikeChapterTitle(_ title: String) -> Bool {
        let pattern = #"^\s*((chapter|ch\.?)\b|\d{1,3}[.:)]?\s|(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b|[ivxlc]+[.:)]\s)"#
        return title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isPartTitle(_ title: String) -> Bool {
        title.range(of: #"^\s*(part|book|section)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
