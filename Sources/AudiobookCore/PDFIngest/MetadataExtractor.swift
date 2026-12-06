import Foundation
import PDFKit

/// Finds a book's title and author. Each value comes from the first source that
/// passes a sanity check: PDF Info dictionary, then title page text, then file name.
public struct MetadataExtractor: Sendable {
    public init() {}

    // MARK: - Public API

    /// Pure and testable: no PDFKit needed.
    public func extract(infoTitle: String?, infoAuthor: String?, firstPages: [PageText],
                        bodyFontSize: Double, fileName: String) -> BookMetadata {
        let pages = Array(firstPages.sorted { $0.pageIndex < $1.pageIndex }.prefix(3))
        let found = findTitleBlock(in: pages, bodyFontSize: bodyFontSize)

        // Title
        var title: String
        var titleSource: MetadataSource
        if let t = infoTitle.map(Self.collapse), !isJunkTitle(t) {
            title = t; titleSource = .pdfInfo
        } else if let f = found {
            title = f.title; titleSource = .titlePage
        } else {
            let tidy = Self.tidyFileName(fileName)
            if tidy.isEmpty {
                title = "Untitled"; titleSource = .none
            } else {
                title = tidy; titleSource = .fileName
            }
        }
        if Self.isAllCaps(title) { title = Self.titleCase(title) }

        // Author
        var author: String?
        var authorSource = MetadataSource.none
        if let a = infoAuthor.map(Self.collapse), !isJunkAuthor(a) {
            author = a; authorSource = .pdfInfo
        } else if let a = findAuthor(in: pages, titleBlock: found) {
            author = a; authorSource = .titlePage
        }
        if let a = author, Self.isAllCaps(a) { author = Self.nameCase(a) }

        return BookMetadata(title: title, titleSource: titleSource,
                            author: author, authorSource: authorSource, isbn: nil)
    }

    /// Convenience: reads documentAttributes, uses the first 3 pages of `extracted`.
    public func extract(from document: PDFDocument, extracted: ExtractedDocument, fileURL: URL) -> BookMetadata {
        let attrs = document.documentAttributes
        return extract(infoTitle: attrs?[PDFDocumentAttribute.titleAttribute] as? String,
                       infoAuthor: attrs?[PDFDocumentAttribute.authorAttribute] as? String,
                       firstPages: Array(extracted.pages.prefix(3)),
                       bodyFontSize: extracted.bodyFontSize,
                       fileName: fileURL.lastPathComponent)
    }

    public func isJunkTitle(_ s: String) -> Bool {
        let t = Self.collapse(s)
        if t.isEmpty { return true }
        // Letters or digits: "1984" is a real title, "1" or "-" is not.
        if t.filter({ $0.isLetter || $0.isNumber }).count < 2 { return true }
        let lower = t.lowercased()
        if lower == "untitled" || lower == "title" { return true }
        if lower.range(of: #"^(untitled|document)[\s_-]*\d*$"#, options: .regularExpression) != nil { return true }
        if lower.hasPrefix("microsoft word -") { return true }
        if lower.range(of: #"\.(docx?|pdf|indd|qxd|txt|rtf|pages|epub)(\b|$)"#, options: .regularExpression) != nil { return true }
        if t.contains("_") && !t.contains(" ") { return true }
        return false
    }

    public func isJunkAuthor(_ s: String) -> Bool {
        let t = Self.collapse(s)
        if t.isEmpty || t.count < 2 { return true }
        let lower = t.lowercased()
        if ["admin", "administrator", "user", "owner", "unknown", "anonymous", "author", "n/a"].contains(lower) { return true }
        if t.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, options: .regularExpression) != nil { return true }
        let tokens = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let software: Set<String> = ["adobe", "indesign", "acrobat", "microsoft", "word", "calibre", "quark",
                                     "quarkxpress", "latex", "pdftex", "xetex", "luatex", "pdflatex",
                                     "libreoffice", "openoffice", "ghostscript", "scribus", "pdfcreator",
                                     "distiller", "pdfwriter", "acrobat", "writer", "pages", "scanner"]
        if tokens.contains(where: { software.contains($0) }) { return true }
        if Self.letterCount(t) < 2 { return true }
        return false
    }

    // MARK: - Title page

    private struct TitleBlock {
        var title: String
        var pageArrayIndex: Int
        /// Index in that page's `lines` of the last merged title line.
        var lastLineIndex: Int
    }

    private func findTitleBlock(in pages: [PageText], bodyFontSize: Double) -> TitleBlock? {
        let threshold = bodyFontSize * 1.3 - 1e-9
        var best: (size: Double, page: Int, line: Int)?
        for (pi, page) in pages.enumerated() {
            for (li, line) in page.lines.enumerated() {
                guard line.fontSize >= threshold, Self.letterCount(line.text) >= 2 else { continue }
                // Strictly larger only: earlier page/line wins ties.
                if best == nil || line.fontSize > best!.size + 0.01 {
                    best = (line.fontSize, pi, li)
                }
            }
        }
        guard let b = best else { return nil }
        let lines = pages[b.page].lines
        var parts = [Self.collapse(lines[b.line].text)]
        var last = b.line
        var next = b.line + 1
        while next < lines.count, abs(lines[next].fontSize - b.size) <= 0.5,
              !lines[next].text.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(Self.collapse(lines[next].text))
            last = next
            next += 1
        }
        return TitleBlock(title: parts.joined(separator: " "), pageArrayIndex: b.page, lastLineIndex: last)
    }

    private func findAuthor(in pages: [PageText], titleBlock: TitleBlock?) -> String? {
        for page in pages {
            for line in page.lines {
                let t = Self.collapse(line.text)
                guard let r = t.range(of: #"^by\s+(.+)$"#, options: [.regularExpression, .caseInsensitive]) else { continue }
                var name = String(t[r]).replacingOccurrences(of: #"^(?i)by\s+"#, with: "", options: .regularExpression)
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:"))
                if !name.isEmpty, !isJunkAuthor(name) { return name }
            }
        }
        if let tb = titleBlock {
            let lines = pages[tb.pageArrayIndex].lines
            let start = tb.lastLineIndex + 1
            if start < lines.count {
                for line in lines[start..<min(lines.count, start + 3)] {
                    let t = Self.collapse(line.text)
                    if Self.looksLikeName(t), !isJunkAuthor(t) { return t }
                }
            }
        }
        return nil
    }

    private static func looksLikeName(_ s: String) -> Bool {
        let words = s.split(separator: " ").map(String.init)
        guard (2...4).contains(words.count) else { return false }
        // Subtitles in title case ("Rules For Focus") are not names.
        let notInNames: Set<String> = ["for", "of", "the", "and", "to", "in", "on", "with", "how", "why",
                                       "what", "your", "my", "our", "a", "an", "from", "into", "about",
                                       "edition", "volume", "book", "part", "guide", "story", "life"]
        if words.contains(where: { notInNames.contains($0.lowercased()) }) { return false }
        let allowed = CharacterSet.letters.union(CharacterSet(charactersIn: ".-'\u{2019}"))
        for w in words {
            guard let first = w.first, first.isUppercase, first.isLetter else { return false }
            if w.unicodeScalars.contains(where: { !allowed.contains($0) }) { return false }
        }
        return true
    }

    // MARK: - File name

    static func tidyFileName(_ fileName: String) -> String {
        var s = fileName
        let exts = ["pdf", "doc", "docx", "indd", "qxd", "txt", "rtf", "pages", "epub"]
        if let e = exts.first(where: { s.lowercased().hasSuffix("." + $0) }) { s.removeLast(e.count + 1) }
        s = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\{[^}]*\}"#, with: " ", options: .regularExpression)
        let junk = #"(?i)\((?=[^)]*(z-?lib|libgen|1lib|ebook|e-book|pdf|epub|mobi|www\.|\.org|\.com|\.net|\.io|anna|retail|ocr|scan))[^)]*\)"#
        s = s.replacingOccurrences(of: junk, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        return collapse(s)
    }

    // MARK: - Text helpers

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func letterCount(_ s: String) -> Int { s.filter { $0.isLetter }.count }

    static func isAllCaps(_ s: String) -> Bool {
        let letters = s.filter { $0.isLetter }
        return letters.count >= 2 && !letters.contains(where: { $0.isLowercase })
    }

    private static let smallWords: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "if", "in",
                                                  "nor", "of", "on", "or", "the", "to", "vs", "via", "with"]

    static func titleCase(_ s: String) -> String {
        let words = s.split(separator: " ").map(String.init)
        var out: [String] = []
        var forceCap = true
        for (i, w) in words.enumerated() {
            let lower = w.lowercased()
            let isLast = i == words.count - 1
            if !forceCap && !isLast && smallWords.contains(lower) {
                out.append(lower)
            } else {
                out.append(capitalizeWord(w))
            }
            forceCap = w.hasSuffix(":") || w.hasSuffix("?") || w.hasSuffix("!") || w.hasSuffix("\u{2014}")
        }
        return out.joined(separator: " ")
    }

    static func nameCase(_ s: String) -> String {
        s.split(separator: " ").map { capitalizeWord(String($0)) }.joined(separator: " ")
    }

    private static func capitalizeWord(_ w: String) -> String {
        w.lowercased().split(separator: "-", omittingEmptySubsequences: false).map { part -> String in
            var chars = Array(part)
            var capNext = true
            for i in chars.indices {
                if capNext, chars[i].isLetter {
                    chars[i] = Character(String(chars[i]).uppercased())
                    capNext = false
                }
                // O'Brien, D'Angelo: capitalise after a one-letter prefix and apostrophe.
                if (chars[i] == "'" || chars[i] == "\u{2019}"), i == 1 { capNext = true }
            }
            return String(chars)
        }.joined(separator: "-")
    }
}
