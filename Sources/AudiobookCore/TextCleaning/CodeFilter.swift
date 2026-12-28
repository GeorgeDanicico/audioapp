import Foundation

/// Step 3b: drops code listings and lines that hold only symbols, which a voice reads out sign by sign or not at all.
///
/// 1. A listing is a run of 2 or more consecutive lines set smaller than body text or in a monospace font. It may
///    cross a page break. A caption ("Listing 4.1 ...") and a line that reads as prose end a run and are kept.
/// 2. Lines without a sign of code at either end of a run (a heading, a list, table rows) are kept. The rest is
///    dropped only when at least half of its lines look like code (`looksLikeCode`) and one of them is certain
///    (`isCertainlyCode`): plain words that end in ";" may be verse or a list.
/// 3. The e-book link "Click here to view code image" is always dropped.
/// 4. Outside a dropped listing, a line with only symbols ("}", "***") is dropped. One with a letter, a number,
///    sentence punctuation or a quote mark is kept.
///
/// When it is unclear whether a small line is code or prose, it is kept.
public struct CodeFilter: Sendable {
    /// Lines at least this many points under the body size are small.
    static let smallerBy = 0.5
    /// A line with this many plain words reads as prose.
    static let proseWords = 5
    static let codeImageLink = "Click here to view code image"

    public init() {}

    public func filter(lines: [LineRecord], layout: BookLayout) -> LineFilterResult {
        let texts = lines.map { Self.withoutLookalikes(CharacterNormalizer.normalizedText($0.text)) }
        var reasons: [Int: RemovalReason] = [:]

        var run: [Int] = []
        /// Inside a "/* ... */" comment of the run, whose lines may read as prose.
        var inComment = false
        /// The page of the caption just passed: a caption may wrap to more lines.
        var captionPage: Int?
        func endRun() {
            func hasSign(_ i: Int) -> Bool { Self.looksLikeCode(texts[i]) || Self.hasCodeMark(texts[i]) }
            if let first = run.firstIndex(where: hasSign), let last = run.lastIndex(where: hasSign), last > first {
                let listing = run[first...last]
                let code = listing.filter { Self.looksLikeCode(texts[$0]) }
                if code.count * 2 >= listing.count, code.contains(where: { Self.isCertainlyCode(texts[$0]) }) {
                    for i in listing { reasons[i] = .code }
                }
            }
            run = []
            inComment = false
        }

        for (i, line) in lines.enumerated() {
            let text = texts[i]
            if text.isEmpty { continue }
            if text == Self.codeImageLink { reasons[i] = .code; continue }
            if Self.isCaption(text) {
                endRun()
                captionPage = line.pageIndex
                continue
            }
            guard line.fontSize <= layout.bodyFontSize - Self.smallerBy || Self.isMonospace(line.fontName) else {
                endRun()
                captionPage = nil
                continue
            }
            if captionPage == line.pageIndex, !Self.looksLikeCode(text), !Self.hasCodeMark(text) { continue }
            captionPage = nil
            if !inComment, Self.readsAsProse(text) { endRun(); continue }
            if text.hasPrefix("/*") { inComment = true }
            if text.contains("*/") { inComment = false }
            run.append(i)
        }
        endRun()

        var kept: [LineRecord] = []
        var removed: [RemovedLine] = []
        for (i, line) in lines.enumerated() {
            if let reason = reasons[i] ?? (Self.isSymbolsOnly(texts[i]) ? .symbols : nil) {
                removed.append(RemovedLine(position: TextPosition(pageIndex: line.pageIndex, lineIndex: line.lineIndex),
                                           text: line.text, reason: reason))
            } else {
                kept.append(line)
            }
        }
        return LineFilterResult(lines: kept, removed: removed)
    }

    // MARK: - Line tests

    /// The text to test, without what only looks like code: web and mail addresses ("https://example.org/a_b", which
    /// become a plain word) and optional plurals ("author(s)"). Punctuation after an address stays.
    static func withoutLookalikes(_ text: String) -> String {
        text.replacing(/(?:\p{L}+:\/\/|www\.|[\p{L}\p{N}._\-]+@)\S*[\p{L}\p{N}\/]/, with: "address")
            .replacing(/(\p{L})\((?:s|es|ies|ren)\)/.ignoresCase()) { $0.output.1 }
    }

    static func isMonospace(_ fontName: String?) -> Bool {
        guard let name = fontName?.lowercased() else { return false }
        return ["courier", "mono", "consolas", "menlo"].contains { name.contains($0) }
    }

    /// "Listing 4.1 Copying a file", "Figure 3", "TABLE A-1".
    static func isCaption(_ text: String) -> Bool {
        text.prefixMatch(of: /(?:figure|table|listing)\s+(?:[a-z][.\-–]?)?\d/.ignoresCase()) != nil
    }

    static func looksLikeCode(_ text: String) -> Bool {
        if let last = text.last, ";{}".contains(last) { return true }
        if ["#include", "#define", "#if", "#endif", "//", "/*"].contains(where: text.hasPrefix) { return true }
        return !text.isEmpty && text.allSatisfy { "(){}[]<> ".contains($0) }
    }

    /// Signs that plain words and their punctuation do not have: `x = 1`, `max_size`, `save()`, `/* */`. A dot inside
    /// a word is not one ("U.S.C.", "a.m.", "example.com"), nor is a bracket after a number ("1983(b)").
    static func hasCodeMark(_ text: String) -> Bool {
        text.contains(/[{}=_]|\/[\/*]|\*\/|(?:^|[^\p{L}\p{N}])\p{L}[\p{L}\p{N}]*\(/)
    }

    /// Looks like code by more than a ";" after plain words.
    static func isCertainlyCode(_ text: String) -> Bool {
        looksLikeCode(text) && (!text.hasSuffix(";") || hasCodeMark(text))
    }

    /// Mostly plain words, and enough of them or a sentence end. An inline name such as `save()` counts as a word;
    /// other signs of code inside a sentence ("If n = 0 the loop stops") do not, but do not rule prose out.
    static func readsAsProse(_ text: String) -> Bool {
        if isCertainlyCode(text.replacing("()", with: "")) || text.contains(/(?:^|\s)\/[\/*]|\*\//) { return false }
        // A declaration: "private static final Money total;", "public static void main(String[] args) throws Error"
        if looksLikeCode(text) || hasCodeMark(text),
           text.prefixMatch(of: /(?:public|private|protected|static|extern|unsigned|typedef|const)\s/) != nil {
            return false
        }
        // A call with its arguments is one word, so the parameters of "int max(int a, int b)" are not counted.
        let words = text.replacing(/[\p{L}\p{N}_]\([^()]+\)?/, with: "=").split(separator: " ")
        let plain = words.filter {
            $0.wholeMatch(of: /["'“‘(\[]*[\p{L}\p{N}][\p{L}\p{N}_.'’\-–—\/]*(?:\(\))?[)\]"'”’.,;:!?…–—]*/) != nil
        }.count
        guard plain * 4 >= words.count * 3 else { return false }
        return plain >= proseWords || ParagraphBuilder.endsSentence(text) || (plain >= 3 && text.hasSuffix(":"))
    }

    static func isSymbolsOnly(_ text: String) -> Bool {
        !text.isEmpty && !text.contains { $0.isLetter || $0.isNumber || ".,;:!?…–—\"'“”‘’„‚«»‹›".contains($0) }
    }
}
