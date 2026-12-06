import Foundation

/// Finds ISBNs printed in a book's front and back matter (usually the copyright page).
public struct ISBNFinder: Sendable {
    public init() {}

    /// Returns unique ISBN-13 digit strings found in the first 15 and last 5 pages.
    /// Labelled ones ("ISBN ...") come first; each group is in order of appearance.
    public func findISBNs(in pages: [PageText]) -> [String] {
        let n = pages.count
        var indices = Array(0..<min(15, n))
        if n > 15 { indices += Array(max(15, n - 5)..<n) }
        return findISBNs(inText: indices.map { pages[$0].text }.joined(separator: "\n"))
    }

    /// String-level helper: unique ISBN-13s, labelled first, in order of appearance.
    public func findISBNs(inText text: String) -> [String] {
        let pattern = #"\d(?:[ \-\x{00A0}\x{2010}-\x{2013}]?\d){8,12}(?:[ \-\x{00A0}\x{2010}-\x{2013}]?[0-9Xx])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var labelled: [String] = [], plain: [String] = []
        var seen = Set<String>()
        let labelRegex = try? NSRegularExpression(pattern: #"(?i)e?-?isbn(?:[ \-]?1[03])?\s*[:：#.]?\s*$"#)

        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Reject matches glued to a preceding digit/letter (e.g. part of a longer number).
            if m.range.location > 0 {
                let prev = ns.character(at: m.range.location - 1)
                if let u = Unicode.Scalar(prev), CharacterSet.alphanumerics.contains(u),
                   !(CharacterSet.letters.contains(u)) { continue }
            }
            let candidate = ns.substring(with: m.range)
            guard let (isbn13, consumed, wasISBN10) = Self.firstValid(in: candidate) else { continue }
            // Label check: text just before the (possibly offset) start of the match.
            let startOffset = m.range.location + consumed
            let prefixStart = max(0, startOffset - 20)
            let prefix = ns.substring(with: NSRange(location: prefixStart, length: startOffset - prefixStart))
            let isLabelled = labelRegex?.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) != nil
            // An unlabelled 10-digit run passes the ISBN-10 checksum by chance about 1 time in 11
            // (phone numbers, catalogue numbers), so ISBN-10s are only accepted with a label.
            if wasISBN10 && !isLabelled { continue }
            guard seen.insert(isbn13).inserted else {
                continue
            }
            if isLabelled { labelled.append(isbn13) } else { plain.append(isbn13) }
        }
        return labelled + plain
    }

    // MARK: - Validation helpers

    /// Returns the ISBN-13 for a valid ISBN-13 or ISBN-10 (hyphens/spaces allowed), else nil.
    public static func normalize(_ s: String) -> String? {
        let chars = s.uppercased().filter { $0.isNumber || $0 == "X" }
        if chars.count == 13, isValidISBN13(chars) { return chars }
        if chars.count == 10, isValidISBN10(chars) { return isbn10To13(chars) }
        return nil
    }

    public static func isValidISBN13(_ s: String) -> Bool {
        let d = s.compactMap { $0.wholeNumberValue }
        guard s.count == 13, d.count == 13, s.hasPrefix("978") || s.hasPrefix("979") else { return false }
        let sum = d.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return sum % 10 == 0
    }

    public static func isValidISBN10(_ s: String) -> Bool {
        let u = Array(s.uppercased())
        guard u.count == 10 else { return false }
        var sum = 0
        for (i, c) in u.enumerated() {
            let v: Int
            if c == "X" { guard i == 9 else { return false }; v = 10 }
            else if let w = c.wholeNumberValue { v = w } else { return false }
            sum += v * (10 - i)
        }
        return sum % 11 == 0
    }

    public static func isbn10To13(_ s: String) -> String? {
        let u = Array(s.uppercased())
        guard u.count == 10 else { return nil }
        let body = "978" + String(u.prefix(9))
        let d = body.compactMap { $0.wholeNumberValue }
        guard d.count == 12 else { return nil }
        let sum = d.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return body + String((10 - sum % 10) % 10)
    }

    /// Within a run of digit groups, finds the leftmost window that is a valid ISBN.
    /// Returns the ISBN-13, the UTF-16 offset in `run` where the window starts, and whether it was an ISBN-10.
    private static func firstValid(in run: String) -> (String, Int, Bool)? {
        // Tokens: (text, utf16 offset)
        var tokens: [(String, Int)] = []
        var cur = "", curStart = 0, offset = 0
        for ch in run {
            if ch.isNumber || ch == "X" || ch == "x" {
                if cur.isEmpty { curStart = offset }
                cur.append(ch)
            } else if !cur.isEmpty { tokens.append((cur, curStart)); cur = "" }
            offset += String(ch).utf16.count
        }
        if !cur.isEmpty { tokens.append((cur, curStart)) }
        for i in tokens.indices {
            var acc = ""
            for j in i..<tokens.count {
                acc += tokens[j].0
                if acc.count == 13, let v = normalize(acc), acc.allSatisfy(\.isNumber) { return (v, tokens[i].1, false) }
                if acc.count == 10, let v = normalize(acc) { return (v, tokens[i].1, true) }
                if acc.count > 13 { break }
            }
        }
        return nil
    }
}
