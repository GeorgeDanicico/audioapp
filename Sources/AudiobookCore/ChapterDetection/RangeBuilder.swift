import Foundation

/// Turns ordered chapter starts into chapters with ranges, previews and length estimates.
///
/// Invariant: the returned sections are contiguous, non-overlapping, in order, and together cover every
/// line of the book exactly once. Nothing is dropped.
///
/// - Each section runs from its start to the next start; the last runs to the end of the book,
///   `TextPosition(pageIndex: pages.count, lineIndex: 0)`.
/// - Lines before the first start form a section titled "Front matter" (`headingLines` 0, match
///   `.estimated`, kind `.front` through `KindClassifier`). It exists only when at least one line precedes
///   the first start.
/// - No starts at all: one section titled "Full text" covers the whole book (`.estimated`, `.body`).
///   The document carries no title metadata, so a generic name is used.
/// - Bad input is repaired: starts are sorted (stable), starts at the same position are reduced to the
///   first one, starts at or past the end of the book are dropped; each repair adds a warning.
///
/// Short sections are handled by three rules (kind is `KindClassifier.kind(for: title)`; merges only happen
/// between sections of the same kind, so body text is never excluded and excluded text never leaks in).
/// A section has a "found heading" when `match` is `.exact`/`.fuzzy` and `headingLines >= 1`. "Real body" means
/// some line after the heading has 3 or more words and is not a bare page number.
/// - A. Found heading and real body: stays standalone, even when short (for example a two-line "Index").
/// - B. Found heading, no real body, under `tinyCharacterLimit` body characters (a part title page, a lone
///   "Dedication"): merges into the NEXT section when it has the same kind. The next section keeps its title,
///   tocLabel and match; its start moves back to the tiny section's start and `headingLines` becomes the number
///   of lines from there through the end of its own heading, so cleanup still drops exactly the heading lines.
///   With no same-kind next, it merges into the previous section of the same kind (that section keeps its
///   heading info; its end moves forward and the lines become its text); otherwise it stays standalone.
/// - C. Anything else under `tinyCharacterLimit` body characters (no found heading: estimated starts, fixed
///   chunks, front matter, "Full text"): merges into the previous same-kind section, else the next same-kind
///   section (which then gets `headingLines` 0 and match `.estimated`, since its start no longer sits on its
///   heading; all lines stay as text), else stays standalone.
/// Merging runs left to right in one pass, so a run of short sections collapses. Each merge adds a warning
/// "Merged short section 'X' into 'Y'".
enum RangeBuilder {
    static let wordsPerMinute = 155.0
    /// A section with fewer characters than this (excluding heading lines) is "tiny".
    static let tinyCharacterLimit = 100
    static let previewLength = 80
    static let frontMatterTitle = "Front matter"
    static let fullTextTitle = "Full text"

    static func build(starts: [ChapterStart], document: ExtractedDocument) -> [DetectedChapter] {
        buildWithWarnings(starts: starts, document: document).chapters
    }

    static func buildWithWarnings(starts: [ChapterStart], document: ExtractedDocument)
        -> (chapters: [DetectedChapter], warnings: [String]) {
        guard !document.pages.isEmpty else { return ([], []) }
        let endOfBook = TextPosition(pageIndex: document.pages.count, lineIndex: 0)
        var warnings: [String] = []
        let cleaned = normalized(starts, endOfBook: endOfBook, warnings: &warnings)

        var sections: [Section] = []
        if cleaned.isEmpty {
            sections.append(Section(title: fullTextTitle, tocLabel: nil, start: TextPosition(pageIndex: 0, lineIndex: 0),
                                    end: endOfBook, headingLines: 0, match: .estimated))
        } else {
            let origin = TextPosition(pageIndex: 0, lineIndex: 0)
            if cleaned[0].position > origin,
               hasLine(from: origin, to: cleaned[0].position, in: document) {
                sections.append(Section(title: frontMatterTitle, tocLabel: nil, start: origin,
                                        end: cleaned[0].position, headingLines: 0, match: .estimated))
            }
            for (i, s) in cleaned.enumerated() {
                let end = i + 1 < cleaned.count ? cleaned[i + 1].position : endOfBook
                sections.append(Section(title: s.title, tocLabel: s.tocLabel, start: s.position, end: end,
                                        headingLines: max(0, s.headingLines), match: s.match))
            }
        }
        for i in sections.indices {
            measure(&sections[i], in: document)
            // Safeguard: a strategy may claim more heading lines than the section has.
            sections[i].headingLines = min(sections[i].headingLines, sections[i].lineCount)
        }

        mergeTiny(&sections, warnings: &warnings)

        let chapters = sections.map { s -> DetectedChapter in
            let stats = stats(of: s, in: document)
            return DetectedChapter(title: s.title, tocLabel: s.tocLabel, kind: s.kind,
                                   start: s.start, end: s.end, headingLines: s.headingLines,
                                   match: s.match, preview: stats.preview, wordCount: stats.words,
                                   estimatedSeconds: Double(stats.words) / wordsPerMinute * 60)
        }
        return (chapters, warnings)
    }

    // MARK: - Sections

    private struct Section {
        var title: String
        var tocLabel: String?
        var start: TextPosition
        var end: TextPosition
        var headingLines: Int
        var match: MatchQuality
        /// Characters in the heading lines and in the lines after them (trimmed, so blank lines count 0).
        var headingChars = 0
        var bodyChars = 0
        var lineCount = 0
        /// Some line after the heading has 3+ words and is not a bare page number.
        var hasRealBody = false

        var kind: ChapterKind { KindClassifier.kind(for: title) }
        var hasFoundHeading: Bool { match != .estimated && headingLines >= 1 }
        var isShort: Bool { bodyChars < RangeBuilder.tinyCharacterLimit }
        var isHeadingOnly: Bool { hasFoundHeading && !hasRealBody && isShort }
        var isOtherShort: Bool { !hasFoundHeading && isShort }

        init(title: String, tocLabel: String?, start: TextPosition, end: TextPosition,
             headingLines: Int, match: MatchQuality) {
            self.title = title; self.tocLabel = tocLabel; self.start = start; self.end = end
            self.headingLines = headingLines; self.match = match
        }
    }

    private static func measure(_ s: inout Section, in doc: ExtractedDocument) {
        var heading = 0, body = 0, n = 0
        var real = false
        forEachLine(from: s.start, to: s.end, in: doc) { line in
            let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if n < s.headingLines {
                heading += t.count
            } else {
                body += t.count
                if !real, !TOCLocator.isBarePageNumber(t), t.split(whereSeparator: \.isWhitespace).count >= 3 { real = true }
            }
            n += 1
            return true
        }
        s.headingChars = heading; s.bodyChars = body; s.lineCount = n; s.hasRealBody = real
    }

    private static func mergeTiny(_ sections: inout [Section], warnings: inout [String]) {
        var i = 0
        while i < sections.count {
            let t = sections[i]
            let headingOnly = t.isHeadingOnly
            guard headingOnly || t.isOtherShort else { i += 1; continue }
            let kind = t.kind
            let prevOK = i > 0 && sections[i - 1].kind == kind
            let nextOK = i + 1 < sections.count && sections[i + 1].kind == kind
            if headingOnly && nextOK {
                var n = sections[i + 1]
                warnings.append("Merged short section '\(t.title)' into '\(n.title)'")
                n.headingLines = t.lineCount + n.headingLines
                n.headingChars += t.headingChars + t.bodyChars
                n.start = t.start
                n.lineCount += t.lineCount
                sections[i + 1] = n                 // title, tocLabel and match are kept
                sections.remove(at: i)
            } else if prevOK {
                warnings.append("Merged short section '\(t.title)' into '\(sections[i - 1].title)'")
                sections[i - 1].end = t.end
                sections[i - 1].bodyChars += t.headingChars + t.bodyChars
                sections[i - 1].lineCount += t.lineCount
                sections[i - 1].hasRealBody = sections[i - 1].hasRealBody || t.hasRealBody
                sections.remove(at: i)
            } else if nextOK {                      // rule C
                var n = sections[i + 1]
                warnings.append("Merged short section '\(t.title)' into '\(n.title)'")
                n.start = t.start
                n.bodyChars += t.headingChars + t.bodyChars + n.headingChars
                n.headingChars = 0
                n.headingLines = 0
                n.match = .estimated
                n.lineCount += t.lineCount
                n.hasRealBody = n.hasRealBody || t.hasRealBody
                sections[i + 1] = n
                sections.remove(at: i)
            } else {
                i += 1
            }
        }
    }

    // MARK: - Input repair

    private static func normalized(_ starts: [ChapterStart], endOfBook: TextPosition,
                                   warnings: inout [String]) -> [ChapterStart] {
        var sorted = starts
        // Stable sort by position.
        sorted = starts.enumerated().sorted { a, b in
            a.element.position != b.element.position ? a.element.position < b.element.position : a.offset < b.offset
        }.map(\.element)
        if sorted != starts { warnings.append("Chapter starts were not in order; they were sorted.") }
        var result: [ChapterStart] = []
        for s in sorted {
            if s.position >= endOfBook || s.position.pageIndex < 0 || s.position.lineIndex < 0 {
                warnings.append("Chapter start \"\(s.title)\" is outside the book and was dropped.")
            } else if let last = result.last, last.position == s.position {
                warnings.append("Chapter starts \"\(last.title)\" and \"\(s.title)\" share a position; the second was dropped.")
            } else {
                result.append(s)
            }
        }
        return result
    }

    // MARK: - Line access

    /// Calls `body` for each line in `[start, end)` in book order, only touching pages in that range.
    /// Stops early when `body` returns false.
    private static func forEachLine(from start: TextPosition, to end: TextPosition, in doc: ExtractedDocument,
                                    _ body: (LineRecord) -> Bool) {
        guard start < end, start.pageIndex < doc.pages.count else { return }
        let lastPage = min(end.pageIndex, doc.pages.count - 1)
        var p = max(0, start.pageIndex)
        while p <= lastPage {
            let lines = doc.pages[p].lines
            let from = p == start.pageIndex ? max(0, start.lineIndex) : 0
            let to = p == end.pageIndex ? min(end.lineIndex, lines.count) : lines.count
            if from < to {
                for k in from..<to where !body(lines[k]) { return }
            }
            p += 1
        }
    }

    private static func hasLine(from start: TextPosition, to end: TextPosition, in doc: ExtractedDocument) -> Bool {
        var found = false
        forEachLine(from: start, to: end, in: doc) { _ in found = true; return false }
        return found
    }

    // MARK: - Preview and counts

    private static func stats(of s: Section, in doc: ExtractedDocument) -> (words: Int, preview: String) {
        var words = 0
        var n = 0
        var preview = ""
        var truncated = false
        forEachLine(from: s.start, to: s.end, in: doc) { line in
            let lineWords = line.text.split(whereSeparator: \.isWhitespace)
            words += lineWords.count
            if n >= s.headingLines && !truncated {
                for w in lineWords {
                    let candidate = preview.isEmpty ? String(w) : preview + " " + w
                    if candidate.count > previewLength {
                        truncated = true
                        break
                    }
                    preview = candidate
                }
            }
            n += 1
            return true
        }
        if truncated {
            // A single word longer than the limit still gets a hard cut so the preview is never empty.
            if preview.isEmpty {
                let first = doc.pages.isEmpty ? "" : firstBodyWord(of: s, in: doc)
                preview = String(first.prefix(previewLength))
            }
            preview += "…"
        }
        return (words, preview)
    }

    private static func firstBodyWord(of s: Section, in doc: ExtractedDocument) -> String {
        var n = 0
        var word = ""
        forEachLine(from: s.start, to: s.end, in: doc) { line in
            defer { n += 1 }
            guard n >= s.headingLines, let w = line.text.split(whereSeparator: \.isWhitespace).first else { return true }
            word = String(w)
            return false
        }
        return word
    }
}
