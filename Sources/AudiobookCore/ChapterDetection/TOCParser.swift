import Foundation

/// One entry of a printed table of contents.
public struct TOCEntry: Sendable, Equatable {
    /// Cleaned title: leaders, page number and wrap breaks removed; "Chapter 3:" prefixes kept.
    public var title: String
    /// The printed Arabic page number. Nil when the entry has no number or a Roman one: front-matter
    /// Roman pages cannot be mapped onto the Arabic body numbering, so only `printedLabel` is kept.
    public var printedPage: Int?
    /// The page label as printed ("7", "iv"), nil when the entry has none.
    public var printedLabel: String?
    /// Nesting level from the left indent: 0 is the leftmost.
    public var level: Int
    /// Position of the entry's first line, and of its last line (differs for wrapped titles).
    public var position: TextPosition
    public var endPosition: TextPosition

    public init(title: String, printedPage: Int? = nil, printedLabel: String? = nil, level: Int = 0,
                position: TextPosition = TextPosition(pageIndex: 0, lineIndex: 0),
                endPosition: TextPosition? = nil) {
        self.title = title; self.printedPage = printedPage; self.printedLabel = printedLabel
        self.level = level; self.position = position; self.endPosition = endPosition ?? position
    }
}

/// Turns the lines of the contents pages into entries.
///
/// Rules:
/// - Skipped: empty lines, the contents heading ("Contents", "Table of Contents", "(continued)"),
///   and bare page numbers (Arabic, or a valid Roman numeral) such as footers.
/// - Number last: title, then leaders (dots, dot-space, ellipsis, tabs, 2+ spaces) or a single space
///   before an Arabic number of up to 3 digits (unless the title ends in a label word such as "Chapter"),
///   then the number. Number first: "7  Chapter One", "7 Chapter One", "1. Chapter One"; Roman first only
///   after a tab or 2+ spaces. A contents page uses number-last unless more lines are number-first.
/// - Number-first lines that also end in a page number ("7 Chapter One ..... 12") use that trailing page. When the
///   leading numbers of a number-first page form a run 0/1, +1, +1 ... (3 or more), they are chapter numbers:
///   the number is stripped from the title and gives no page (nil page and label).
/// - Roman page labels give `printedPage == nil` and keep the label.
/// - A numberless line is joined with the next numbered line (wrapped title) when the next line is
///   indented deeper or equal and: the first ends with ":" "," "-" or a connector word ("of", "and", ...),
///   or the next starts lowercase, or (indented deeper, and the first is not a part-style label
///   like "Part One: Fear"). Different bold or a larger font on the first line never joins; a next line
///   indented less never joins. Otherwise the numberless line is its own entry (part titles).
/// - A list with no page number anywhere (title-only contents, or a chapter-number run) wraps by position: a
///   line joins the title above when it is in the same style and sits much closer to it than entries sit to
///   each other (< 0.6 x the page's median line pitch), or the title above is open-ended; never a line that
///   starts the next number of a chapter-number run.
/// - Level: distinct left x positions of entry starts, of the first contents page, with later pages shifted to
///   line up with its indents (6 pt tolerance), leftmost is level 0. Wrapped
///   continuation lines do not count. Part lines ("Part I: FEAR") set apart by style (bold or larger than most
///   entries) and not at the left margin, typically centered, are level 0 and every other entry one deeper.
public struct TOCParser: Sendable {
    public init() {}

    public static func parse(pages: [PageText]) -> [TOCEntry] { TOCParser().parse(pages: pages) }

    public static func parse(document: ExtractedDocument, tocPages: [Int]) -> [TOCEntry] {
        parse(pages: tocPages.filter { document.pages.indices.contains($0) }.map { document.pages[$0] })
    }

    public func parse(pages: [PageText]) -> [TOCEntry] {
        var items: [Item] = []
        for page in pages {
            for line in page.lines {
                let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !Self.isFooter(text), !TOCLocator.isContentsHeading(text) else { continue }
                items.append(Item(line: line, text: text))
            }
        }
        let leadingMode = items.filter { $0.leading != nil && $0.trailing == nil }.count
            > items.filter { $0.trailing != nil }.count
        // Number-first mode: leading numbers that run 0/1, +1, +1, ... (at least 3) are chapter numbers,
        // not pages: they are stripped from the title and give no page.
        var leadingRun = false
        if leadingMode {
            let nums = items.compactMap { $0.leading }.compactMap { Int($0.label) }
            leadingRun = nums.count >= 3 && nums.count == items.filter { $0.leading != nil }.count
                && (nums[0] == 0 || nums[0] == 1) && zip(nums, nums.dropFirst()).allSatisfy { $1 == $0 + 1 }
        }
        for i in items.indices {
            var split = leadingMode ? items[i].leading : items[i].trailing
            if leadingMode, let lead = items[i].leading {
                if let tail = Self.splitTrailing(lead.title) {
                    // "7 Chapter One ..... 12": the trailing page wins; the leading number is a chapter
                    // number only when the run holds (then stripped), else it stays part of the title.
                    split = leadingRun ? tail : items[i].trailing ?? tail
                } else if leadingRun {
                    split = Split(title: lead.title, label: "")
                }
            } else if leadingMode {
                split = items[i].trailing
            }
            if let split {
                items[i].title = split.title
                items[i].label = split.label.isEmpty ? nil : split.label
            } else { items[i].title = Self.clean(items[i].text); items[i].label = nil }
            items[i].isNumbered = split != nil
        }

        // Group lines into entries. A list with no page numbers at all ("run mode") wraps by position instead.
        let runMode = !items.isEmpty && items.allSatisfy { $0.label == nil }
        let pitches = runMode ? Self.medianPitches(items) : [:]
        var groups: [[Item]] = []
        var pending: [Item] = []
        func flush() { if !pending.isEmpty { groups.append(pending); pending = [] } }
        for item in items {
            if runMode {
                if let last = pending.last, Self.runContinues(last, pending[0], item, leadingRun: leadingRun,
                                                              medianPitch: pitches[item.position.pageIndex]) {
                    pending.append(item)
                } else {
                    flush()
                    pending = [item]
                }
                continue
            }
            if let last = pending.last, !last.isNumbered, Self.continues(last, pending[0], item) {
                pending.append(item)
                if item.isNumbered { flush() }
            } else {
                flush()
                pending = [item]
                if item.isNumbered { flush() }
            }
        }
        flush()

        // Levels from the entry start indents. The first contents page defines the reference indents
        // (clusters of x, 6 pt tolerance, measured from its leftmost entry). Each later page is shifted to
        // line its leftmost entry up with the nearest reference indent, so a page printed with a shifted
        // margin gets the same levels, and a continuation page with no top-level entry keeps its depth.
        func clusters(_ xs: [Double]) -> [Double] {
            var result: [Double] = []
            for x in xs.sorted() where result.last.map({ x - $0 > 6 }) ?? true { result.append(x) }
            return result
        }
        let firstPage = groups.map { $0[0].position.pageIndex }.min() ?? 0
        let firstXs = groups.filter { $0[0].position.pageIndex == firstPage }.map { $0[0].x }
        let firstLeft = firstXs.min() ?? 0
        let reference = clusters(firstXs.map { $0 - firstLeft })
        var origin: [Int: Double] = [firstPage: firstLeft]
        for g in groups where origin[g[0].position.pageIndex] == nil {
            let page = g[0].position.pageIndex
            let left = groups.filter { $0[0].position.pageIndex == page }.map { $0[0].x }.min() ?? 0
            let nearest = reference.min { abs(left - firstLeft - $0) < abs(left - firstLeft - $1) } ?? 0
            origin[page] = left - nearest
        }
        func relativeX(_ g: [Item]) -> Double { g[0].x - (origin[g[0].position.pageIndex] ?? 0) }
        // Part lines set apart by style (bold or larger than most entries) and not at the left margin, as in a
        // contents with centered "Part I: FEAR" lines: they are level 0 whatever their x, the rest one deeper.
        let styledParts = Self.styledPartGroups(groups, relativeX: relativeX)
        let clusterStarts = clusters(groups.indices.filter { !styledParts.contains($0) }.map { relativeX(groups[$0]) })
        func level(_ x: Double) -> Int { clusterStarts.lastIndex { $0 <= x + 6 } ?? 0 }

        return groups.enumerated().compactMap { index, group in
            let title = group.map(\.title).filter { !$0.isEmpty }.joined(separator: " ")
            guard title.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            let label = group.last?.label
            let isArabic = label.map { $0.allSatisfy(\.isNumber) } ?? false
            return TOCEntry(title: title, printedPage: isArabic ? label.flatMap { Int($0) } : nil,
                            printedLabel: label,
                            level: styledParts.isEmpty ? level(relativeX(group))
                                : styledParts.contains(index) ? 0 : level(relativeX(group)) + 1,
                            position: group[0].position, endPosition: group[group.count - 1].position)
        }
    }

    // MARK: - Joining

    private static let connectors: Set<String> = ["of", "the", "and", "a", "an", "in", "on", "to", "for", "with",
                                                  "or", "&", "from", "by", "at", "as"]
    private static let partLabels: Set<String> = ["part", "book", "section", "volume", "vol.", "unit"]

    /// Whether `next` continues the wrapped title that `first` started (`last` is its latest line).
    private static func continues(_ last: Item, _ first: Item, _ next: Item) -> Bool {
        if first.line.isBold != next.line.isBold { return false }
        if first.line.fontSize > next.line.fontSize + 0.5 { return false }
        let deeper = next.x > first.x + 6
        if next.x < first.x - 6 { return false }
        let tail = last.title.lowercased()
        let lastWord = tail.split(separator: " ").last.map(String.init) ?? ""
        let openEnded = tail.hasSuffix(":") || tail.hasSuffix(",") || tail.hasSuffix("-") || connectors.contains(lastWord)
        let lowercaseStart = next.title.first?.isLowercase ?? false
        if openEnded || lowercaseStart { return true }
        let firstWord = first.title.lowercased().split(separator: " ").first.map(String.init) ?? ""
        if partLabels.contains(firstWord) { return false }
        return deeper
    }

    /// Median distance between the tops of consecutive lines, per contents page.
    private static func medianPitches(_ items: [Item]) -> [Int: Double] {
        var byPage: [Int: [Double]] = [:]
        for (a, b) in zip(items, items.dropFirst()) where a.position.pageIndex == b.position.pageIndex {
            guard let ta = a.line.bounds?.minY, let tb = b.line.bounds?.minY, tb > ta else { continue }
            byPage[a.position.pageIndex, default: []].append(Double(tb - ta))
        }
        return byPage.mapValues { $0.sorted()[$0.count / 2] }
    }

    /// Run mode (no page numbers anywhere): `next` continues the title when it is on the same page, in the
    /// same style, not indented less, does not start a numbered entry of a chapter-number run, and either
    /// sits much closer to the line above than entries sit to each other (< 0.6 x the page's median pitch),
    /// or the title so far is open-ended ("…:", "… of") and the next line is not set apart further than usual.
    private static func runContinues(_ last: Item, _ first: Item, _ next: Item, leadingRun: Bool,
                                     medianPitch: Double?) -> Bool {
        guard next.position.pageIndex == last.position.pageIndex,
              first.line.isBold == next.line.isBold, abs(first.line.fontSize - next.line.fontSize) <= 0.5,
              next.x >= first.x - 6, !(leadingRun && next.leading != nil),
              let medianPitch, let ta = last.line.bounds?.minY, let tb = next.line.bounds?.minY else { return false }
        let pitch = Double(tb - ta)
        if pitch < 0.6 * medianPitch { return true }
        let tail = last.title.lowercased()
        let lastWord = tail.split(separator: " ").last.map(String.init) ?? ""
        let openEnded = tail.hasSuffix(":") || tail.hasSuffix(",") || tail.hasSuffix("-") || connectors.contains(lastWord)
        return openEnded && pitch <= 1.05 * medianPitch
    }

    /// Indices of groups that are part lines ("Part I: …", "Book Two") set apart by style (bold, or a font
    /// 0.5 pt larger, unlike most entries) and not at the leftmost indent. Empty when there are none.
    private static func styledPartGroups(_ groups: [[Item]], relativeX: ([Item]) -> Double) -> Set<Int> {
        guard groups.count >= 3 else { return [] }
        let boldShare = Double(groups.filter { $0[0].line.isBold }.count) / Double(groups.count)
        let sizes = groups.map { $0[0].line.fontSize }.sorted()
        let typicalSize = sizes[sizes.count / 2]
        let left = groups.map(relativeX).min() ?? 0
        let parts = Set(groups.indices.filter { i in
            let line = groups[i][0].line
            let title = groups[i].map(\.title).joined(separator: " ")
            let setApart = (line.isBold && boldShare < 0.5) || line.fontSize > typicalSize + 0.5
            return TOCStrategy.isPartTitle(title) && setApart && relativeX(groups[i]) > left + 6
        })
        return parts
    }

    // MARK: - Line parsing

    private struct Split { var title: String; var label: String }

    private struct Item {
        var line: LineRecord
        var text: String
        var title = ""
        var label: String?
        var isNumbered = false
        var trailing: Split?
        var leading: Split?
        var x: Double { Double(line.bounds?.minX ?? 0) }
        var position: TextPosition { TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex) }

        init(line: LineRecord, text: String) {
            self.line = line; self.text = text
            trailing = TOCParser.splitTrailing(text)
            leading = TOCParser.splitLeading(text)
        }
    }

    private static let romanChars = "[ivxlcdmIVXLCDM]{1,8}"
    private static let leaderEnding = try! NSRegularExpression(
        pattern: "^(\\S.*?)(?:[.…·_]{2,}|\\.\\s\\.|\\t|\\s{2,})[\\s.…·_]*(\\d{1,4}|\(romanChars))$")
    private static let spaceEnding = try! NSRegularExpression(pattern: "^(\\S.*\\S)\\s(\\d{1,3})$")
    private static let leadingArabic = try! NSRegularExpression(pattern: "^(\\d{1,3})\\.?\\s+(\\p{L}.*)$")
    private static let leadingRoman = try! NSRegularExpression(pattern: "^(\(romanChars))(?:\\t|\\s{2,})(\\p{L}.*)$")

    private static func groups(_ regex: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }

    private static func splitTrailing(_ s: String) -> Split? {
        if let g = groups(leaderEnding, s), g.count == 2, isPageLabel(g[1]) {
            let title = clean(g[0])
            return title.isEmpty ? nil : Split(title: title, label: g[1])
        }
        guard let g = groups(spaceEnding, s), g.count == 2 else { return nil }
        let title = clean(g[0])
        let lastWord = title.split(separator: " ").last.map { $0.lowercased() } ?? ""
        guard title.count >= 3, !TOCLocator.labelWords.contains(lastWord) else { return nil }
        return Split(title: title, label: g[1])
    }

    private static func splitLeading(_ s: String) -> Split? {
        if let g = groups(leadingArabic, s), g.count == 2 { return Split(title: clean(g[1]), label: g[0]) }
        if let g = groups(leadingRoman, s), g.count == 2, romanValue(g[0]) != nil {
            return Split(title: clean(g[1]), label: g[0])
        }
        return nil
    }

    private static func isPageLabel(_ s: String) -> Bool { s.allSatisfy(\.isNumber) || romanValue(s) != nil }

    private static func isFooter(_ s: String) -> Bool {
        guard TOCLocator.isBarePageNumber(s) else { return false }
        let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "-–—[]() \t"))
        return isPageLabel(core)
    }

    /// Value of a well-formed Roman numeral (any case), else nil.
    static func romanValue(_ s: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        let chars = Array(s.lowercased())
        guard !chars.isEmpty, chars.allSatisfy({ values[$0] != nil }) else { return nil }
        var total = 0
        for (i, c) in chars.enumerated() {
            let v = values[c]!
            if i + 1 < chars.count, values[chars[i + 1]]! > v { total -= v } else { total += v }
        }
        // Reject non-canonical forms ("iiii", "vx") by round-tripping.
        return canonicalRoman(total) == s.lowercased() ? total : nil
    }

    private static func canonicalRoman(_ n: Int) -> String {
        let table: [(Int, String)] = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
                                      (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var n = n, out = ""
        for (v, s) in table { while n >= v { out += s; n -= v } }
        return out
    }

    /// Trailing leaders removed and spaces collapsed.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*(?:[.…·_]\\s*){2,}$", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*…$", with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }
}
