import Foundation
@testable import AudiobookCore

/// Expected chapter list for a book (`<book>.expected.json`). Same schema as `toc-offset.expected.json`:
/// `sections` of {title, kind, start{pageIndex,lineIndex}, headingLines?}, optional `tocPages` / `pageOffset`.
/// Extras: per-entry `note`, top-level `knownIssues` (strings). An entry is "Title" or "Title: reason" (split at the
/// first ":"; the title part must equal the chapter title exactly, ignoring case and punctuation, no prefix matching),
/// or "order" (all order diffs), "tocPages", "pageOffset". A chapter's title also covers its own order diff. Unknown keys (`_comment`, `headingText`, ...) are ignored.
struct ExpectedBook: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var title: String
        var kind: ChapterKind
        var start: TextPosition
        var headingLines: Int?
        var printedPage: Int?
        var note: String?
    }
    var sections: [Entry]
    var tocPages: [Int]?
    var pageOffset: Int?
    var knownIssues: [String]?

    static func load(_ url: URL) throws -> ExpectedBook {
        try JSONDecoder().decode(ExpectedBook.self, from: Data(contentsOf: url))
    }

    /// A draft built from a detection result, for a human to correct.
    init(draftFrom result: DetectionResult) {
        sections = result.chapters.map { c in
            Entry(title: c.title, kind: c.kind, start: c.start, headingLines: c.headingLines,
                  printedPage: result.pageOffset.map { c.start.pageIndex - $0 }, note: nil)
        }
        tocPages = result.tocPages
        pageOffset = result.pageOffset
        knownIssues = []
    }

    init(sections: [Entry], tocPages: [Int]? = nil, pageOffset: Int? = nil, knownIssues: [String]? = nil) {
        self.sections = sections; self.tocPages = tocPages
        self.pageOffset = pageOffset; self.knownIssues = knownIssues
    }

    func draftJSON() throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try enc.encode(self), as: UTF8.self)
    }
}

enum ChapterDiff: Equatable {
    case missing(title: String, expectedStart: TextPosition)
    case extra(title: String, start: TextPosition)
    case moved(title: String, expected: TextPosition, actual: TextPosition)
    case kind(title: String, expected: ChapterKind, actual: ChapterKind)
    case headingLines(title: String, expected: Int, actual: Int)
    case order(title: String)
    case tocPages(expected: [Int], actual: [Int])
    case pageOffset(expected: Int, actual: Int?)

    /// The word a `knownIssues` entry uses to refer to this diff.
    var subject: String {
        switch self {
        case .missing(let t, _), .extra(let t, _), .moved(let t, _, _), .kind(let t, _, _),
             .headingLines(let t, _, _), .order(let t): return t
        case .tocPages: return "tocPages"
        case .pageOffset: return "pageOffset"
        }
    }

    var description: String {
        func p(_ x: TextPosition) -> String { "\(x.pageIndex):\(x.lineIndex)" }
        switch self {
        case .missing(let t, let s): return "missing  \"\(t)\" (expected at \(p(s)))"
        case .extra(let t, let s): return "extra    \"\(t)\" (found at \(p(s)))"
        case .moved(let t, let e, let a): return "moved    \"\(t)\" expected \(p(e)), got \(p(a))"
        case .kind(let t, let e, let a): return "kind     \"\(t)\" expected \(e.rawValue), got \(a.rawValue)"
        case .headingLines(let t, let e, let a): return "heading  \"\(t)\" expected \(e) lines, got \(a)"
        case .order(let t): return "order    \"\(t)\" is out of order"
        case .tocPages(let e, let a): return "tocPages expected \(e), got \(a)"
        case .pageOffset(let e, let a): return "pageOffset expected \(e), got \(a.map(String.init) ?? "nil")"
        }
    }
}

struct ChapterComparison {
    /// Diffs not covered by a known issue: these fail the test.
    var failures: [ChapterDiff]
    /// Diffs covered by a known issue: reported only.
    var known: [ChapterDiff]
    var passed: Bool { failures.isEmpty }

    static func compare(expected: ExpectedBook, actual: DetectionResult) -> ChapterComparison {
        var diffs: [ChapterDiff] = []
        let actualKeys = actual.chapters.map { TitleNormalizer.normalize($0.title) }
        var used = Set<Int>()
        var matchedActualIndex: [(entry: ExpectedBook.Entry, index: Int)] = []

        for e in expected.sections {
            let key = TitleNormalizer.normalize(e.title)
            // First unused actual with the same normalized title; for duplicate titles prefer the nearest start.
            let candidates = actualKeys.indices.filter { !used.contains($0) && actualKeys[$0] == key }
            guard let i = candidates.min(by: { distance(actual.chapters[$0].start, e.start) < distance(actual.chapters[$1].start, e.start) }) else {
                diffs.append(.missing(title: e.title, expectedStart: e.start)); continue
            }
            used.insert(i)
            matchedActualIndex.append((e, i))
            let a = actual.chapters[i]
            if a.start != e.start { diffs.append(.moved(title: e.title, expected: e.start, actual: a.start)) }
            if a.kind != e.kind { diffs.append(.kind(title: e.title, expected: e.kind, actual: a.kind)) }
            if let h = e.headingLines, h != a.headingLines {
                diffs.append(.headingLines(title: e.title, expected: h, actual: a.headingLines))
            }
        }
        for (i, c) in actual.chapters.enumerated() where !used.contains(i) {
            diffs.append(.extra(title: c.title, start: c.start))
        }
        var maxSeen = -1
        for m in matchedActualIndex {
            if m.index < maxSeen { diffs.append(.order(title: m.entry.title)) } else { maxSeen = m.index }
        }
        if let t = expected.tocPages, t != actual.tocPages { diffs.append(.tocPages(expected: t, actual: actual.tocPages)) }
        if let o = expected.pageOffset, o != actual.pageOffset { diffs.append(.pageOffset(expected: o, actual: actual.pageOffset)) }

        let issues = (expected.knownIssues ?? []).map(Self.parseIssue)
        var failures: [ChapterDiff] = [], known: [ChapterDiff] = []
        for d in diffs {
            if issues.contains(where: { Self.covers($0, d) }) { known.append(d) } else { failures.append(d) }
        }
        return ChapterComparison(failures: failures, known: known)
    }

    /// A knownIssues entry split at the first ":" into a title part and a reason; `whole` is the full entry.
    private static func parseIssue(_ s: String) -> (whole: String, title: String) {
        let title = s.firstIndex(of: ":").map { String(s[..<$0]) } ?? s
        return (light(s), light(title))
    }

    /// An entry covers a diff when its title part (or the whole entry, for titles that contain ":") equals the diff's
    /// subject exactly. "order" covers every order diff; "tocPages" / "pageOffset" cover those diffs.
    private static func covers(_ issue: (whole: String, title: String), _ d: ChapterDiff) -> Bool {
        switch d {
        case .tocPages: return issue.title == "tocpages"
        case .pageOffset: return issue.title == "pageoffset"
        case .order(let t): return issue.title == "order" || matches(issue, t)
        default: return matches(issue, d.subject)
        }
    }

    private static func matches(_ issue: (whole: String, title: String), _ subject: String) -> Bool {
        let s = light(subject)
        return !s.isEmpty && (issue.title == s || issue.whole == s)
    }

    /// Light normalization: lowercase, fold accents, drop punctuation, collapse spaces. No label stripping,
    /// so "Chapter 3" and "Part Two" stay distinct from other titles.
    static func light(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let kept = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    private static func distance(_ a: TextPosition, _ b: TextPosition) -> Int {
        abs(a.pageIndex - b.pageIndex) * 10_000 + abs(a.lineIndex - b.lineIndex)
    }
}
