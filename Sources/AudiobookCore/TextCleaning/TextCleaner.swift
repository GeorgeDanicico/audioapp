import Foundation
import NaturalLanguage

/// Job: turn raw PDF text into speakable text. Pipeline: select lines, FurnitureFilter, FootnoteFilter,
/// CodeFilter, ParagraphBuilder, HyphenJoiner, CharacterNormalizer, SentenceSplitter. See docs/MILESTONE-1.3-PLAN.md.
public struct TextCleaner: Sendable {
    /// Bump when cleanup output changes, so cached cleaned chapters are cleaned again.
    /// 2: dotted initials before a name ("J.P. Morgan") stay in one sentence.
    /// 3: a gap no longer breaks a paragraph whose text runs on mid-sentence.
    /// 4: digits that are not footnote markers ("User1") stay in the extracted lines, and paragraphs without a
    /// letter or number are no longer spoken, which shifts the numbers of cached paragraph audio. Small text at the
    /// bottom of a page is dropped only with evidence of a note, and unit powers ("km²") stay. A superscript
    /// after a year ("1984²") is a footnote marker. Headings, epigraphs
    /// and number-like body lines at a page edge are no longer dropped as headers or page numbers.
    /// Code listings and lines with only symbols are dropped.
    public static let version = 4

    public init() {}

    /// Profiles the book on the fly, then cleans. Prefer passing a saved `BookLayout`.
    public static func clean(document: ExtractedDocument, range: ChapterRange, isBodyChapter: Bool = true,
                             language: String? = nil, fallbackTitle: String? = nil) -> CleanedChapter {
        clean(document: document, range: range, layout: LayoutProfiler().profile(document),
              isBodyChapter: isBodyChapter, language: language, fallbackTitle: fallbackTitle)
    }

    /// Page with more than this fraction of its in-range lines removed gets a warning.
    static let manyRemovalsFraction = 1.0 / 3.0
    /// A chunk longer than this many characters gets a warning.
    static let veryLongChunk = 300

    /// `fallbackTitle` is the detected chapter title (bookmark or contents entry). It replaces the heading-line title
    /// when the heading is missing (drawn as an image), looks damaged (letters lost to ligatures, split capitals) or has
    /// the same words; see `chooseTitle`.
    public static func clean(document: ExtractedDocument, range: ChapterRange, layout: BookLayout,
                             isBodyChapter: Bool = true, language: String? = nil,
                             fallbackTitle: String? = nil) -> CleanedChapter {
        var stats = CleanupStats()
        var warnings: [String] = []

        // 1. Select the lines in range; the first `headingLines` of them are the title.
        var heading: [String] = []
        var body: [LineRecord] = []
        var n = 0
        var p = max(0, range.start.pageIndex)
        while p < document.pages.count, p <= range.end.pageIndex {
            let pageLines = document.pages[p].lines
            let from = p == range.start.pageIndex ? max(0, range.start.lineIndex) : 0
            let to = p == range.end.pageIndex ? min(range.end.lineIndex, pageLines.count) : pageLines.count
            if from < to {
                for k in from..<to {
                    if n < range.headingLines { heading.append(pageLines[k].text) } else { body.append(pageLines[k]) }
                    n += 1
                }
            }
            p += 1
        }
        let headingTitle = CharacterNormalizer.normalize(heading.joined(separator: " ")).text
        let title = chooseTitle(heading: headingTitle, fallback: fallbackTitle)

        // 2-3b. Page furniture, footnotes and code.
        var removed: [RemovedLine] = []
        let furniture = FurnitureFilter().filter(lines: body, document: document, layout: layout, chapterTitle: title.isEmpty ? nil : title)
        removed += furniture.removed; warnings += furniture.warnings
        let notes = FootnoteFilter().filterWithCount(lines: furniture.lines, document: document, layout: layout,
                                                     isBodyChapter: isBodyChapter)
        removed += notes.result.removed; warnings += notes.result.warnings
        let code = CodeFilter().filter(lines: notes.result.lines, layout: layout)
        removed += code.removed; warnings += code.warnings
        stats.markersRemoved = notes.markersRemoved
        for r in removed {
            switch r.reason {
            case .runningHeader: stats.headersRemoved += 1
            case .runningFooter: stats.footersRemoved += 1
            case .pageNumber: stats.pageNumbersRemoved += 1
            case .footnote: stats.footnoteLinesRemoved += 1
            case .code: stats.codeLinesRemoved += 1
            case .symbols: stats.symbolLinesRemoved += 1
            }
        }
        warnings += manyRemovalWarnings(removed: removed, body: body)

        // 6 (before 4-5). Fix characters line by line, so ligatures are expanded before hyphens are checked.
        let fixedLines: [LineRecord] = code.lines.map { line in
            let fixed = CharacterNormalizer.normalize(line.text)
            stats.charactersFixed += fixed.fixes
            var copy = line
            copy.text = fixed.text
            return copy
        }

        // 4-5. Paragraphs and hyphens.
        var drafts = ParagraphBuilder().build(lines: fixedLines, layout: layout, warnings: &warnings)
        drafts = HyphenJoiner(language: language).join(drafts, stats: &stats)
        drafts = drafts.map { var d = $0; d.text = CharacterNormalizer.normalizedText(d.text); return d }
            .filter { !$0.text.isEmpty }
        // A styled opening "I" or "A" (drop cap or initial) often comes without its space: "Ispent my college years".
        let isWord = SystemSpellChecker.checker(language: language)
        for k in drafts.indices where !drafts[k].isHeading
            && (drafts[k].startsAfterHeading || !drafts[..<k].contains { !$0.isHeading }) {
            drafts[k].text = separateGluedInitial(drafts[k].text, isWord: isWord)
        }

        // 7. Sentences, numbered across the whole chapter.
        let splitter = SentenceSplitter(language: language.map { NLLanguage($0) })
        var paragraphs: [CleanedParagraph] = []
        var next = 0
        for d in drafts {
            let cp = splitter.split(d, startIndex: next)
            next += cp.sentences.count
            paragraphs.append(cp)
        }

        stats.paragraphs = paragraphs.count
        stats.sentences = next
        stats.chunks = paragraphs.reduce(0) { $0 + $1.sentences.reduce(0) { $0 + $1.chunks.count } }
        let longest = paragraphs.flatMap(\.sentences).flatMap(\.chunks).map(\.count).max() ?? 0
        if longest > veryLongChunk {
            let count = paragraphs.flatMap(\.sentences).flatMap(\.chunks).filter { $0.count > veryLongChunk }.count
            warnings.append("very long chunk: \(count) chunk(s) over \(veryLongChunk) characters (longest \(longest))")
        }
        return CleanedChapter(chapterID: range.chapterID, title: title, paragraphs: paragraphs,
                              stats: stats, warnings: warnings, removed: removed)
    }

    // MARK: Opening initial

    /// "Ispent my college years" → "I spent my college years": a paragraph opening with "I" or "A" glued to a
    /// lowercase word gets the space back only when the glued word is not a word and the rest is. "It", "Is", "In",
    /// "After" and "Again" are words and stay; a name like "Ithaca" stays because "thaca" is not a word.
    static func separateGluedInitial(_ text: String, isWord: HyphenJoiner.WordCheck) -> String {
        guard let first = text.first, first == "I" || first == "A" else { return text }
        let word = String(text.prefix(while: { $0.isLetter }))
        let rest = word.dropFirst()
        guard let second = rest.first, second.isLowercase, !isWord(word), isWord(String(rest)) else { return text }
        return String(first) + " " + text.dropFirst()
    }

    // MARK: Title

    /// The title to speak: the heading lines' text, or `fallback` (the detected title) when
    /// - the heading is empty (the heading is an image, or the range has no heading lines);
    /// - the heading looks damaged: it starts with a lowercase letter ("e Call We Fear", "Th" lost to a ligature) or
    ///   has a lone capital before a lowercase word ("W ants", "T aken"; "A" and "I" are words and allowed);
    /// - its words differ from the fallback's ("Never Let em Intimidate You"), or are the same words (the detected
    ///   title then wins for its case and punctuation: "Part I: Fear" over "PART I FEAR").
    /// The heading is kept only when it has every word of the fallback and more ("Chapter 3 The Start" over a
    /// bookmark "The Start"), or when there is no fallback.
    static func chooseTitle(heading: String, fallback: String?) -> String {
        let f = CharacterNormalizer.normalize(fallback ?? "").text
        guard !f.isEmpty else { return heading }
        guard !heading.isEmpty, !looksDamaged(heading) else { return f }
        let h = titleWords(heading), fw = titleWords(f)
        if h.count > fw.count, Set(fw).isSubset(of: Set(h)) { return heading }
        return f
    }

    /// Signs that a heading lost letters to ligature glyphs or was split at a capital.
    static func looksDamaged(_ title: String) -> Bool {
        if let first = title.first(where: { $0.isLetter }), first.isLowercase { return true }
        let words = title.split(separator: " ")
        for (a, b) in zip(words, words.dropFirst()) {
            if a.count == 1, let c = a.first, c.isUppercase, !"AIO".contains(c),
               let n = b.first, n.isLowercase { return true }
        }
        return false
    }

    /// Lowercased words of letters and digits; apostrophes are dropped ("Don’t" is "dont"), other marks separate.
    static func titleWords(_ s: String) -> [String] {
        var t = ""
        for ch in s.lowercased().folding(options: .diacriticInsensitive, locale: nil) {
            if ch.isLetter || ch.isNumber { t.append(ch) } else if !"'’ʼ".contains(ch) { t.append(" ") }
        }
        return t.split(separator: " ").map(String.init)
    }

    /// "many removals on page N" for each page that lost more than a third of its in-range lines.
    static func manyRemovalWarnings(removed: [RemovedLine], body: [LineRecord]) -> [String] {
        var total: [Int: Int] = [:]
        for l in body { total[l.pageIndex, default: 0] += 1 }
        var gone: [Int: Int] = [:]
        for r in removed { gone[r.position.pageIndex, default: 0] += 1 }
        return gone.keys.sorted().compactMap { page in
            let t = total[page] ?? 0
            guard t > 0, Double(gone[page]!) > Double(t) * manyRemovalsFraction else { return nil }
            return "many removals on page \(page + 1): \(gone[page]!) of \(t) lines"
        }
    }
}
