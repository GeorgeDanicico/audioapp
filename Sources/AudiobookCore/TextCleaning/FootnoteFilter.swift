import Foundation

/// Step 3: drops footnote blocks and leftover superscript markers.
///
/// A footnote block is the run of lines at the end of a page that are all smaller than
/// `smallFontFactor` x body size, start in the lower `1 - lowerZoneStart` of the page and lie below the
/// last body-size line. A page with no body-size line (a small-print page such as a copyright page) is never
/// treated as footnotes, and neither is small text that does not reach the lower part of the page.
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

        var dropped = Set<Int>()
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
            dropped.formUnion(block)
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
            if stripped.count > 0 {
                line.text = stripped.text
                markers += stripped.count
            }
            if line.fontSize >= smallLimit, Self.hasPlainDigitMarker(line.text) { digitHits += 1 }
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

    /// Removes runs of superscript digits that directly follow a letter or punctuation mark.
    /// Returns the new text and the number of runs removed.
    static func stripSuperscripts(_ text: String) -> (text: String, count: Int) {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var count = 0
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if superscripts.contains(s), let prev = out.last, isLetterOrPunctuation(prev) {
                while i < scalars.count, superscripts.contains(scalars[i]) { i += 1 }
                count += 1
                continue
            }
            out.append(s)
            i += 1
        }
        guard count > 0 else { return (text, 0) }
        var result = String(out)
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return (result, count)
    }

    private static func isLetterOrPunctuation(_ s: Unicode.Scalar) -> Bool {
        s.properties.isAlphabetic || CharacterSet.punctuationCharacters.contains(s)
    }

    /// A word ending in punctuation followed by 1-3 plain digits, such as "text.12".
    private static func hasPlainDigitMarker(_ text: String) -> Bool {
        text.range(of: #"\p{L}[.,;:!?)"'\u{2019}\u{201D}]+\d{1,3}(?=\s|$)"#, options: .regularExpression) != nil
    }
}
