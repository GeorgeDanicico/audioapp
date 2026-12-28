import Foundation

/// Step 3: drops footnote blocks and leftover superscript markers.
///
/// The small tail of a page is the run of lines at its end that are all smaller than `smallFontFactor` x body
/// size, start in the lower `1 - lowerZoneStart` of the page and lie below the last body-size line. A page with no
/// body-size line (a small-print page such as a copyright page) has no tail, and neither has small text that does
/// not reach the lower part of the page.
///
/// Small text at the bottom is not enough to drop it (it may be code, a table or a caption). The tail is dropped
/// from its first line that starts a note: a 1-3 digit number, or `*`, `†`, `‡` or `§` before a word, that matches a
/// marker in the chapter's lines. A `*` line inside a closed "/* ... */" comment starts no
/// note. The lines before the note
/// start are kept. A tail with no note start is dropped
/// only as a continuation: it starts with a lowercase letter and the previous page's footnotes were dropped.
/// Number markers are those removed at ingest, superscript digits and plain digits after punctuation. `²` and `³`
/// after a unit ("km²") or "mc", and superscripts after a number that is not a year ("1024²", but not "1984²"), are
/// not markers and stay in the text. A symbol is a marker when it directly follows
/// a letter, digit or punctuation and is followed by a space, punctuation or the line end; the "*" of "/*" or "*/"
/// is not one.
/// Front and back matter must not be passed through here: call with `isBodyChapter: false` to skip it.
public struct FootnoteFilter: Sendable {
    /// Lines below this fraction of the body size are small print.
    public static let smallFontFactor = 0.85
    /// A footnote block must start at or below this fraction of the page height (from the top).
    public static let lowerZoneStart = 0.6

    public init() {}

    public func filter(lines: [LineRecord], document: ExtractedDocument, layout: BookLayout,
                       isBodyChapter: Bool = true) -> LineFilterResult {
        filterWithCount(lines: lines, document: document, layout: layout, isBodyChapter: isBodyChapter).result
    }

    /// Same as `filter`, plus the number of footnote markers removed: those already removed at ingest
    /// (`removedFootnoteMarkers` of kept lines) and superscript runs removed here.
    public func filterWithCount(lines: [LineRecord], document: ExtractedDocument, layout: BookLayout,
                                isBodyChapter: Bool = true) -> (result: LineFilterResult, markersRemoved: Int) {
        guard isBodyChapter else { return (LineFilterResult(lines: lines), 0) }
        let body = layout.bodyFontSize
        let smallLimit = body * Self.smallFontFactor

        // Group line indices by page, keeping input order.
        var pageOrder: [Int] = []
        var byPage: [Int: [Int]] = [:]
        for (i, line) in lines.enumerated() {
            if byPage[line.pageIndex] == nil { pageOrder.append(line.pageIndex) }
            byPage[line.pageIndex, default: []].append(i)
        }

        var chapterMarkers = Set<String>()
        var commentLines = Set<Int>() // lines that begin inside a "/* ... */" comment
        var inComment = false
        var pending: [Int] = [] // count as comment lines only once a "*/" is found
        for (i, line) in lines.enumerated() {
            if inComment { pending.append(i) }
            // "/*" opens at the line start, after a space or after code punctuation: "src/*" is a path.
            for match in line.text.matches(of: /(?:^|[\s;{}(),])\/\*|\*\//) {
                inComment = !match.output.hasSuffix("/")
                if !inComment {
                    commentLines.formUnion(pending)
                    pending = []
                }
            }
            chapterMarkers.formUnion(Self.symbolMarkers(line.text))
            let found = line.removedFootnoteMarkers + Self.stripSuperscripts(line.text).markers
                + Self.plainDigitMarkers(line.text)
            for marker in found {
                chapterMarkers.formUnion(marker.split { !$0.isNumber }.map(String.init))
            }
        }

        var dropped = Set<Int>()
        var pagesWithNotes = Set<Int>()
        for page in pageOrder {
            let indices = byPage[page] ?? []
            var pageHeight = 0.0
            if let p = document.pages.first(where: { $0.pageIndex == page }) {
                pageHeight = p.height
            } else {
                for i in indices { pageHeight = max(pageHeight, Double(lines[i].bounds?.maxY ?? 0)) }
            }
            guard pageHeight > 0 else { continue }

            func isSmall(_ line: LineRecord) -> Bool { line.bounds != nil && line.fontSize < smallLimit }

            // Trailing run of small lines after the last line that is not small.
            var start = indices.count
            while start > 0, isSmall(lines[indices[start - 1]]) { start -= 1 }
            guard start > 0, start < indices.count else { continue } // no body text, or no small tail
            let block = indices[start...]
            let lastBodyBottom = indices[..<start].compactMap { lines[$0].bounds?.maxY }.max() ?? 0
            let firstTop = block.compactMap { lines[$0].bounds?.minY }.min() ?? 0
            guard firstTop >= Self.lowerZoneStart * pageHeight,
                  firstTop >= lastBodyBottom - 0.5 else { continue }
            if let note = block.firstIndex(where: {
                Self.startsNote(lines[$0].text, markers: chapterMarkers,
                                inComment: commentLines.contains($0))
            }) {
                dropped.formUnion(indices[note...])
            } else if pagesWithNotes.contains(page - 1), lines[indices[start]].text.first?.isLowercase == true {
                dropped.formUnion(block)
            } else {
                continue
            }
            pagesWithNotes.insert(page)
        }

        var kept: [LineRecord] = []
        var removed: [RemovedLine] = []
        var markers = 0
        var digitHits = 0
        for (i, line) in lines.enumerated() {
            if dropped.contains(i) {
                removed.append(RemovedLine(
                    position: TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex),
                    text: line.text, reason: .footnote))
                continue
            }
            var line = line
            markers += line.removedFootnoteMarkers.count
            let stripped = Self.stripSuperscripts(line.text)
            if !stripped.markers.isEmpty {
                line.text = stripped.text
                markers += stripped.markers.count
            }
            if line.fontSize >= smallLimit, !Self.plainDigitMarkers(line.text).isEmpty { digitHits += 1 }
            kept.append(line)
        }

        var warnings: [String] = []
        if digitHits > 0 {
            warnings.append("\(digitHits) line\(digitHits == 1 ? "" : "s") end a word with plain digits after punctuation "
                + "(possible footnote markers); kept because they cannot be told from real numbers")
        }
        return (LineFilterResult(lines: kept, removed: removed, warnings: warnings), markers)
    }

    // MARK: - Helpers

    private static let superscripts: Set<Unicode.Scalar> = [
        "\u{00B9}", "\u{00B2}", "\u{00B3}", "\u{2070}",
        "\u{2074}", "\u{2075}", "\u{2076}", "\u{2077}", "\u{2078}", "\u{2079}",
    ]

    /// Words whose "²" or "³" is a power, not a footnote marker.
    private static let unitWords: Set<String> = ["m", "cm", "mm", "km", "ft", "mi", "mc"]

    /// Removes runs of superscript digits that directly follow a letter, a punctuation mark or a year, except a "²"
    /// or "³" after one of `unitWords`. Returns the new text and the removed runs as plain digits.
    static func stripSuperscripts(_ text: String) -> (text: String, markers: [String]) {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var markers: [String] = []
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if superscripts.contains(s), let prev = out.last,
               isLetterOrPunctuation(prev) || LineExtractor.endsWithYear(String(out)) {
                var run = String.UnicodeScalarView()
                while i < scalars.count, superscripts.contains(scalars[i]) { run.append(scalars[i]); i += 1 }
                let power = String(run)
                let word = String(String(out).reversed().prefix(while: \.isLetter).reversed())
                if (power == "\u{00B2}" || power == "\u{00B3}") && unitWords.contains(word) {
                    out.append(contentsOf: run)
                } else {
                    markers.append(power.precomposedStringWithCompatibilityMapping)
                }
                continue
            }
            out.append(s)
            i += 1
        }
        guard !markers.isEmpty else { return (text, []) }
        var result = String(out)
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return (result, markers)
    }

    private static func isLetterOrPunctuation(_ s: Unicode.Scalar) -> Bool {
        s.properties.isAlphabetic || CharacterSet.punctuationCharacters.contains(s)
    }

    /// The digits of each word ending in punctuation followed by 1-3 plain digits, such as "text.12".
    private static func plainDigitMarkers(_ text: String) -> [String] {
        let pattern = /\p{L}[.,;:!?)"'\u{2019}\u{201D}]+(\d{1,3})(?=\s|$)/
        return text.matches(of: pattern).map { String($0.output.1) }
    }

    /// The symbols used as footnote markers, such as "word*" or "end.†".
    private static func symbolMarkers(_ text: String) -> [String] {
        let pattern = /[[\p{L}\p{N}\p{P}]--[\/*†‡§]]([*†‡§]+)(?=\s|$|[\p{P}--[\/*†‡§]])/
        return text.matches(of: pattern).map { String($0.output.1) }
    }

    /// Whether a small line opens a footnote: a symbol in `markers` before a word (a "*" not `inComment`), or a number
    /// in `markers` ("1 See", "1. See", "1ibid.", "¹See"). A longer number, a decimal ("1.5 GB") or an ordinal
    /// ("1st") is not a note number.
    private static func startsNote(_ text: String, markers: Set<String>, inComment: Bool) -> Bool {
        if let match = text.prefixMatch(of: /\s*([*†‡§]+)\s*["'“‘(]?\p{L}/) {
            let symbol = String(match.output.1)
            return markers.contains(symbol) && !(inComment && symbol.hasPrefix("*"))
        }
        let numbered = /\s*(?:(\d{1,3})[.)]?(?=\s|$|(?!(?:st|nd|rd|th)(?!\p{L}))\p{L}|["'“‘(])|([¹²³⁰⁴⁵⁶⁷⁸⁹]{1,3})(?![¹²³⁰⁴⁵⁶⁷⁸⁹]))/
        guard let match = text.prefixMatch(of: numbered),
              let number = match.output.1 ?? match.output.2 else { return false }
        return markers.contains(String(number).precomposedStringWithCompatibilityMapping)
    }
}
