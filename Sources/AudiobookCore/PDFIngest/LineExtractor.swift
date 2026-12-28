import Foundation
import CoreGraphics
import PDFKit
import AppKit

/// Turns PDF pages into a table of visual lines (text, font size, bold, position).
///
/// PDFKit's `attributedString` gives text with `\n` at each visual line end and a font
/// per run, but no positions; `selection(for:)` gives a line's rectangle. This combines both.
/// Headers, footers and page numbers stay (cleanup happens later); only footnote markers are taken out of
/// a line's `text`.
public struct LineExtractor: Sendable {
    /// Bump when the extracted lines change, so stored documents are extracted again from their PDF
    /// (`LibraryStore.loadDocument`).
    /// 1: small digits that are part of the text ("User1", "D3") stay. Older documents have no version.
    public static let version = 1

    public init() {}

    /// Extracts every page and computes the document's body font size.
    public func extract(_ document: PDFDocument) -> ExtractedDocument {
        var pages: [PageText] = []
        pages.reserveCapacity(document.pageCount)
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            pages.append(extractPage(page, index: i))
        }
        return ExtractedDocument(pages: pages, bodyFontSize: Self.bodyFontSize(of: pages),
                                 outline: Self.outline(of: document), extractorVersion: Self.version)
    }

    /// The bookmarks flattened depth-first, or nil when the PDF has none.
    static func outline(of document: PDFDocument) -> [OutlineEntry]? {
        guard let root = document.outlineRoot, root.numberOfChildren > 0 else { return nil }
        var entries: [OutlineEntry] = []
        func walk(_ node: PDFOutline, level: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                var pageIndex: Int?
                var top: Double?
                if let page = destination?.page {
                    let index = document.index(for: page)
                    if index != NSNotFound, index >= 0, index < document.pageCount { pageIndex = index }
                    let box = page.bounds(for: .cropBox)
                    let y = Double(destination!.point.y)
                    // kPDFDestinationUnspecifiedValue (FLT_MAX) and other values off the page mean "no y".
                    if pageIndex != nil, y.isFinite, y > Double(box.minY), y <= Double(box.maxY) + 1 {
                        top = max(0, Double(box.maxY) - y)
                    }
                }
                let title = (child.label ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                entries.append(OutlineEntry(title: title, level: level, pageIndex: pageIndex, top: top))
                walk(child, level: level + 1)
            }
        }
        walk(root, level: 0)
        return entries.isEmpty ? nil : entries
    }

    /// Extracts the lines of one page, in reading order.
    public func extractPage(_ page: PDFPage, index: Int) -> PageText {
        let box = page.bounds(for: .cropBox)
        let attr = page.attributedString ?? NSAttributedString()
        let ns = attr.string as NSString
        var lines: [LineRecord] = []

        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: [.byLines, .substringNotRequired]) { _, r, _, _ in
            guard r.length > 0 else { return }
            let raw = ns.substring(with: r)
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            var record = Self.makeLine(attr: attr, ns: ns, range: r, raw: raw, pageIndex: index)
            record.bounds = Self.lineBounds(page: page, range: r, box: box)
            lines.append(record)
        }

        lines = Self.readingOrder(lines)
        lines = Self.mergeRowFragments(lines)
        lines = Self.mergeDropCaps(lines)
        for i in lines.indices { lines[i].lineIndex = i }
        return PageText(pageIndex: index, width: Double(box.width), height: Double(box.height),
                        text: attr.string, lines: lines)
    }

    // MARK: - Fonts

    static func fontIsBold(_ f: NSFont) -> Bool {
        if f.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        let n = f.fontName.lowercased()
        return n.contains("bold") || n.contains("black") || n.contains("heavy") || n.contains("semibold")
    }

    private struct Run {
        var range: NSRange   // absolute, in the page string
        var size: Double     // rounded to 0.1 pt; 0 when no font
        var bold: Bool
        var name: String?
    }

    private static func makeLine(attr: NSAttributedString, ns: NSString, range r: NSRange,
                                 raw: String, pageIndex: Int) -> LineRecord {
        var runs: [Run] = []
        attr.enumerateAttribute(.font, in: r, options: []) { v, sub, _ in
            if let f = v as? NSFont {
                runs.append(Run(range: sub, size: (Double(f.pointSize) * 10).rounded() / 10,
                                bold: fontIsBold(f), name: f.fontName))
            } else {
                runs.append(Run(range: sub, size: 0, bold: false, name: nil))
            }
        }

        // Dominant size / bold / name, weighted by non-space characters.
        var sizeW: [Double: Int] = [:]
        var nameW: [String: Int] = [:]
        var boldN = 0, total = 0
        for run in runs {
            let n = nonSpaceCount(ns.substring(with: run.range))
            guard n > 0 else { continue }
            total += n
            if run.bold { boldN += n }
            sizeW[run.size, default: 0] += n
            if let name = run.name { nameW[name, default: 0] += n }
        }
        let dom = mostCommon(sizeW) ?? 0
        let fontName = mostCommon(nameW)
        let isBold = total > 0 && boldN * 2 > total

        // Footnote markers: digits in a clearly smaller font, where the text around them allows it.
        let line = raw as NSString
        let lineChars = Array(raw.utf16)
        var removals: [NSRange] = []   // relative to the line
        var markers: [String] = []
        for run in runs where run.size > 0 && run.size < dom * 0.8 {
            let runText = ns.substring(with: run.range)
            var i = run.range.location - r.location
            let end = i + run.range.length
            while i < end {
                guard isASCIIDigit(lineChars[i]) else { i += 1; continue }
                let start = i
                while i < end && isASCIIDigit(lineChars[i]) { i += 1 }
                guard isFootnoteMarker(run: runText, before: line.substring(to: start),
                                       after: line.substring(from: i).first) else { continue }
                let rr = NSRange(location: start, length: i - start)
                removals.append(rr)
                markers.append(line.substring(with: rr))
            }
        }
        var text = raw
        if !removals.isEmpty {
            let m = NSMutableString(string: raw)
            for rr in removals.sorted(by: { $0.location > $1.location }) {
                m.deleteCharacters(in: rr)
            }
            text = m as String
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return LineRecord(pageIndex: pageIndex, lineIndex: 0,
                          rangeLocation: r.location, rangeLength: r.length,
                          rawText: raw, text: text, fontSize: dom, isBold: isBold,
                          fontName: fontName, bounds: nil, removedFootnoteMarkers: markers)
    }

    /// Whether a group of small digits is a footnote marker ("her1 in", "mud.”6") and not part of the text
    /// ("User1", "D3", "CO2", "19.99"). After a digit and punctuation they are a marker only when the number is a
    /// year with a period and a space or the line end follows ("in 1929.3 The"). When it is unclear the digits stay:
    /// reading a marker aloud is better than losing a number.
    /// - Parameters:
    ///   - run: the whole small-font run the digits are in.
    ///   - before: the line up to the digits.
    ///   - after: the character after the digits; nil at the end of the line.
    static func isFootnoteMarker(run: String, before: String, after: Character?) -> Bool {
        // A run with anything but digits and note separators is small text, such as code.
        guard run.allSatisfy({ ("0"..."9").contains($0) || $0.isWhitespace || ",;".contains($0) }) else { return false }
        if let after, after.isLetter || after.isNumber || after == "/" { return false }
        guard let previous = before.last else { return false }
        if ".,;:!?)]\"'”’»".contains(previous) {
            guard before.dropLast().last?.isNumber == true else { return true }
            return previous == "." && after?.isWhitespace != false && endsWithYear(String(before.dropLast()))
        }
        guard previous.isLetter else { return false }
        // The word may hold apostrophes ("don’t1"). One letter or two capitals make a name with the digit.
        let letters = before.reversed().prefix { $0.isLetter || $0 == "'" || $0 == "’" }.filter(\.isLetter)
        return letters.count > 2 || (letters.count == 2 && !letters.allSatisfy(\.isUppercase))
    }

    /// A year, as a regular expression: a four-digit number from 1500 to 2099 that is not part of a word, a longer
    /// number ("3.1984") or a price ("$1999").
    static let yearPattern = #"(?<![\p{L}\p{N}\p{Sc}]|\p{N}[.,]|\p{Sc}\s)(?:1[5-9]|20)[0-9]{2}"#

    static func endsWithYear(_ text: String) -> Bool {
        text.range(of: yearPattern + #"\z"#, options: .regularExpression) != nil
    }

    private static func isASCIIDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
    private static func nonSpaceCount(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 + (CharacterSet.whitespacesAndNewlines.contains($1) ? 0 : 1) }
    }
    /// Highest weight wins; ties broken by key so results are deterministic.
    private static func mostCommon<K: Comparable>(_ w: [K: Int]) -> K? {
        w.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    // MARK: - Geometry

    /// Line rectangle with a top-left origin relative to the crop box; nil when unknown.
    private static func lineBounds(page: PDFPage, range: NSRange, box: CGRect) -> CGRect? {
        guard let sel = page.selection(for: range) else { return nil }
        let b = sel.bounds(for: page)
        guard !b.isNull, !b.isInfinite, b.width > 0, b.height > 0 else { return nil }
        return CGRect(x: b.minX - box.minX, y: box.maxY - b.maxY, width: b.width, height: b.height)
    }

    /// Top to bottom; lines on the same visual row (vertical overlap > 50%) left to right.
    /// Keeps PDFKit's order when any line lacks bounds.
    static func readingOrder(_ lines: [LineRecord]) -> [LineRecord] {
        guard lines.count > 1, lines.allSatisfy({ $0.bounds != nil }) else { return lines }
        // Stable sort by top edge (ties keep PDFKit order).
        let sorted = lines.enumerated().sorted {
            let a = $0.element.bounds!.minY, b = $1.element.bounds!.minY
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)

        var rows: [[LineRecord]] = []
        for line in sorted {
            let lb = line.bounds!
            if let anchor = rows.last?.first?.bounds {
                let overlap = min(anchor.maxY, lb.maxY) - max(anchor.minY, lb.minY)
                let smaller = min(anchor.height, lb.height)
                if smaller > 0 && overlap > 0.5 * smaller {
                    rows[rows.count - 1].append(line)
                    continue
                }
            }
            rows.append([line])
        }
        return rows.flatMap { row in
            row.enumerated().sorted {
                let a = $0.element.bounds!.minX, b = $1.element.bounds!.minX
                return a != b ? a < b : $0.offset < $1.offset
            }.map(\.element)
        }
    }

    // MARK: - Fragments

    /// Joins pieces of one visual line that PDFKit returned as separate lines, for example
    /// a heading in small caps ("P" + "art I: FEAR") or a heading split around a ligature.
    /// Pieces must sit on the same row, be close together and have a similar font size.
    /// Expects lines in reading order; does nothing when any line lacks bounds.
    static func mergeRowFragments(_ lines: [LineRecord]) -> [LineRecord] {
        guard lines.count > 1, lines.allSatisfy({ $0.bounds != nil }) else { return lines }
        var out: [LineRecord] = [lines[0]]
        for line in lines.dropFirst() {
            let prev = out[out.count - 1]
            let a = prev.bounds!, b = line.bounds!
            let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            let sameRow = overlap > 0.5 * min(a.height, b.height)
            let size = max(prev.fontSize, line.fontSize, 1)
            let gap = b.minX - a.maxX
            let similarSize = prev.fontSize > 0 && line.fontSize > 0
                && max(prev.fontSize, line.fontSize) / min(prev.fontSize, line.fontSize) < 1.25
            guard sameRow, similarSize, gap > -2, gap < 1.5 * size else { out.append(line); continue }
            let separator = gap < 0.15 * size ? "" : " "
            out[out.count - 1] = join(prev, line, separator: separator, keepStyleOf: prev.text.count >= line.text.count ? prev : line)
        }
        return out
    }

    /// Joins a drop cap (a large first letter spanning several lines, "W" + "hat forces ...")
    /// with the line it starts. The result keeps the body line's size and position, so the
    /// big letter is not mistaken for a heading.
    static func mergeDropCaps(_ lines: [LineRecord]) -> [LineRecord] {
        guard lines.count > 1, lines.allSatisfy({ $0.bounds != nil }) else { return lines }
        var out = lines
        var i = 0
        while i < out.count {
            let cap = out[i]
            let letter = cap.text
            guard letter.count == 1, letter.first!.isLetter, let cb = cap.bounds else { i += 1; continue }
            // The partner is one of the next two lines: to the right of the letter,
            // starting within its height, in a font at most half as large.
            var partner: Int?
            for j in (i + 1)..<min(i + 3, out.count) {
                let l = out[j], lb = l.bounds!
                if lb.minX >= cb.maxX - 2, lb.minY >= cb.minY - 4, lb.minY < cb.maxY,
                   l.fontSize > 0, cap.fontSize >= 2 * l.fontSize,
                   let first = l.rawText.first, first.isLowercase || first.isWhitespace {
                    partner = j; break
                }
            }
            guard let j = partner else { i += 1; continue }
            // "W" + "hat" joins directly; "I" + " went" keeps the space PDFKit gave.
            let separator = out[j].rawText.first!.isWhitespace ? " " : ""
            out[j] = join(cap, out[j], separator: separator, keepStyleOf: out[j], keepBoundsOf: out[j])
            out.remove(at: i)
        }
        return out
    }

    /// `first` + separator + `second`, with size, bold and font from `keepStyleOf`.
    private static func join(_ first: LineRecord, _ second: LineRecord, separator: String,
                             keepStyleOf style: LineRecord, keepBoundsOf boundsSource: LineRecord? = nil) -> LineRecord {
        var r = style
        r.text = first.text + separator + second.text
        r.rawText = first.rawText + separator + second.rawText
        let start = min(first.rangeLocation, second.rangeLocation)
        let end = max(first.rangeLocation + first.rangeLength, second.rangeLocation + second.rangeLength)
        r.rangeLocation = start
        r.rangeLength = end - start
        r.bounds = boundsSource?.bounds ?? first.bounds!.union(second.bounds!)
        r.removedFootnoteMarkers = first.removedFootnoteMarkers + second.removedFootnoteMarkers
        return r
    }

    // MARK: - Body size

    /// Most common size rounded to 0.5 pt, weighted by `text` character count; 12 when empty.
    static func bodyFontSize(of pages: [PageText]) -> Double {
        var w: [Double: Int] = [:]
        for p in pages {
            for l in p.lines where l.fontSize > 0 {
                w[(l.fontSize * 2).rounded() / 2, default: 0] += l.text.count
            }
        }
        return mostCommon(w) ?? 12
    }
}
