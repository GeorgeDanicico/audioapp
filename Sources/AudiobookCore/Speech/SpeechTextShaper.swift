import Foundation

/// Rewrites a paragraph for the ear just before it is spoken. The stored, displayed text is never changed.
///
/// Rules, in order: citation marks are dropped; `&` becomes "and"; common abbreviations are spelled out;
/// number ranges ("1914–1918") read "to"; dashes become a comma pause; "..." becomes an ellipsis; Roman
/// numerals after Chapter/Book/Part/... (and a heading that is only a numeral) become digits; a middle initial
/// loses its period ("Jesse L. Livermore"), so Kokoro does not end the sentence there; an opening single
/// quote becomes `'`, so Kokoro does not glue the quoted word to the one before ("an ‘edge’"); "$20k" (also
/// M/B, £ and €) becomes "20 thousand dollars"; "read" after have/was/... and "lives" after he/she/... are
/// respelled so they are said as the verb, and the adjective "live" ("went live", "live music") as "lyve"; a heading's leading
/// number loses its full stop ("6. Tails, You Win" → "6: Tails, You Win") and the spoken chapter title (a
/// heading paragraph with no sentences) says "Chapter" before a bare number ("Chapter 6: Tails, You Win"):
/// alone before a period, the number was said as a clipped sentence of its own; an all-caps paragraph becomes
/// title case (so it is not spelled out); a heading gets a final period so it is said with a falling,
/// finished tone.
///
/// Sentences are shaped with the same rules (and the paragraph's caps decision), so each shaped sentence can
/// still be found in the shaped paragraph for timing. Pure. Bump `version` whenever the output changes,
/// so chapters rendered with older rules are rendered again.
public enum SpeechTextShaper {
    public static let version = 4

    /// The paragraph with its text and sentences shaped; sentence indexes are kept.
    public static func shape(_ paragraph: CleanedParagraph) -> CleanedParagraph {
        let caps = isMostlyUppercase(paragraph.text)
        var out = paragraph
        // The spoken chapter title is the one heading without sentences (`RenderQueue.speakList`).
        let isTitle = paragraph.isHeading && paragraph.sentences.isEmpty
        out.text = shape(paragraph.text, isHeading: paragraph.isHeading, caps: caps, isTitle: isTitle)
        // A heading's one sentence is its whole text, so it is shaped as the heading too.
        out.sentences = paragraph.sentences.map { sentence in
            var s = sentence
            s.text = shape(sentence.text, isHeading: paragraph.isHeading, caps: caps)
            s.chunks = sentence.chunks.map { shape($0, isHeading: paragraph.isHeading, caps: caps) }
            return s
        }
        return out
    }

    /// One piece of text. `caps` nil decides from the text itself. `isTitle`: the spoken chapter title.
    public static func shape(_ text: String, isHeading: Bool = false, caps: Bool? = nil,
                             isTitle: Bool = false) -> String {
        var s = text
        for rule in rules { s = rule.apply(s) }
        s = romanAfterKeywords(s)
        if isHeading, let whole = romanHeading(s) { s = whole }
        if isHeading { s = headingNumber(s, isTitle: isTitle) }
        if caps ?? isMostlyUppercase(text) { s = titleCase(s) }
        s = tidy(s)
        if isHeading, let last = s.last, !".!?…:;".contains(last) { s += "." }
        return s
    }

    // MARK: - Rules

    private struct Rule {
        let regex: NSRegularExpression
        let template: String
        init(_ pattern: String, _ template: String, options: NSRegularExpression.Options = []) {
            // The patterns are constants: a failure here is a programming error caught by the tests.
            regex = try! NSRegularExpression(pattern: pattern, options: options)
            self.template = template
        }
        func apply(_ s: String) -> String {
            regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
    }

    private static let rules: [Rule] = [
        // Citation and footnote marks: [12], [3, 4], [5–7], superscript digits.
        Rule(#"\s?\[\d+(?:\s*[,–-]\s*\d+)*\]"#, ""),
        // A mark the sentence splitter cut in two ("more.[" | "3] Next").
        Rule(#"\s?\[[\d,\s–-]*$"#, ""),
        Rule(#"^\s*\d+(?:\s*[,–-]\s*\d+)*\]\s*"#, ""),
        Rule("[⁰¹²³⁴⁵⁶⁷⁸⁹]+", ""),
        Rule(#"\s*&\s*"#, " and "),
        // Money with a thousand/million/billion suffix: Kokoro read "$20k" as "dollar twenty k". "k" may be
        // set apart ("$20 k", a line joined across a gap); M and B must touch the number ("$5 M&A" is not money).
        Rule(#"\$\s?(\d[\d,]*(?:\.\d+)?)\s?[kK]\b"#, "$1 thousand dollars"),
        Rule(#"\$\s?(\d[\d,]*(?:\.\d+)?)(?:[mM]|mn|MM)\b"#, "$1 million dollars"),
        Rule(#"\$\s?(\d[\d,]*(?:\.\d+)?)(?:[bB]|bn|BN)\b"#, "$1 billion dollars"),
        Rule(#"£\s?(\d[\d,]*(?:\.\d+)?)\s?[kK]\b"#, "$1 thousand pounds"),
        Rule(#"£\s?(\d[\d,]*(?:\.\d+)?)(?:[mM]|mn)\b"#, "$1 million pounds"),
        Rule(#"£\s?(\d[\d,]*(?:\.\d+)?)(?:[bB]|bn)\b"#, "$1 billion pounds"),
        Rule(#"€\s?(\d[\d,]*(?:\.\d+)?)\s?[kK]\b"#, "$1 thousand euros"),
        Rule(#"€\s?(\d[\d,]*(?:\.\d+)?)(?:[mM]|mn)\b"#, "$1 million euros"),
        Rule(#"€\s?(\d[\d,]*(?:\.\d+)?)(?:[bB]|bn)\b"#, "$1 billion euros"),
        // Abbreviations.
        Rule(#"\bMr\.(?=\s)"#, "Mister"),
        Rule(#"\bMrs\.(?=\s)"#, "Missus"),
        Rule(#"\bDr\.(?=\s+\p{Lu})"#, "Doctor"),
        Rule(#"\bProf\.(?=\s+\p{Lu})"#, "Professor"),
        Rule(#"\bSt\.(?=\s+\p{Lu})"#, "Saint"),
        Rule(#"\be\.\s?g\.,?"#, "for example,", options: .caseInsensitive),
        Rule(#"\bi\.\s?e\.,?"#, "that is,", options: .caseInsensitive),
        Rule(#"\betc\.(?=\s*[,;:)])"#, "et cetera"),
        Rule(#"\betc\."#, "et cetera."),
        Rule(#"\bvs\."#, "versus"),
        Rule(#"\bcf\."#, "compare"),
        Rule(#"\bpp\.\s*(?=\d)"#, "pages "),
        Rule(#"\bp\.\s*(?=\d)"#, "page "),
        Rule(#"\b[Vv]ol\.\s*(?=[\dIVXLC])"#, "volume "),
        Rule(#"\b[Cc]h\.\s*(?=\d)"#, "chapter "),
        Rule(#"\bNo\.\s*(?=\d)"#, "number "),
        Rule(#"\bca\.\s*(?=\d)"#, "circa "),
        // A single capital initial before a capitalized word ("Jesse L. Livermore", "J. P. Morgan"), the same
        // case `SentenceSplitter` keeps inside one sentence: Kokoro would end the sentence at the period and
        // start the name after it cold.
        Rule(#"(?<=^|[\s“‘"'(\[])(\p{Lu})\.(?=\s+\p{Lu})"#, "$1"),
        // Kokoro's normalizer deletes the space before an opening single quote ("an ‘edge’" → "an‘edge’"),
        // which reads as one unknown word.
        Rule("‘", "'"),
        // Heteronyms a neighbor decides: the past participle "read" and the verb "lives".
        Rule(#"\b((?:have|has|had|having|was|were|been|being|is|are|be)\s+)read\b"#, "$1red",
             options: .caseInsensitive),
        Rule(#"\b((?:he|she|it|who|one)\s+)lives\b"#, "$1livs", options: .caseInsensitive),
        // "live": Kokoro says the verb /lɪv/ by default (`KokoroPronunciations`), so the adjective is respelled
        // "lyve" where its neighbors decide it: after go/went/is/was... ("it went live", "we are live") and before
        // the nouns it describes ("live music", "a live-action film").
        Rule(#"\b((?:go|goes|going|gone|went|is|are|was|were|be|been|being)\s+)live\b"#, "$1lyve",
             options: .caseInsensitive),
        Rule(#"\blive(?=[\s-]+(?:music|broadcasts?|broadcasting|audiences?|shows?|performances?|performing|"#
             + #"events?|concerts?|gigs?|tv|television|radio|streams?|streaming|streamed|feeds?|coverage|"#
             + #"recordings?|albums?|footage|action|wires?|bait|ammunition|ammo|rounds|animals?|cattle|"#
             + #"chat|demos?|versions?|data|trading|updates?|blog|blogging|webcasts?|telecasts?|sessions?|"#
             + #"studio|audio|video|theat(?:er|re)|comedy|commentary|on\s+air)\b)"#, "lyve",
             options: .caseInsensitive),
        // Ranges before dashes, so "1914–1918" reads "1914 to 1918".
        // En dash only: hyphens between digits are often dates or codes ("2023-05-01").
        Rule(#"(\d)\s*–\s*(\d)"#, "$1 to $2"),
        // Dashes as a short pause.
        Rule(#"\s*(?:—|―|--)\s*"#, ", "),
        Rule(#"\s+–\s+"#, ", "),
        Rule(#"\.\s?\.\s?\."#, "…"),
    ]

    private static let keywordRoman = try! NSRegularExpression(
        pattern: #"\b((?i:chapter|book|part|volume|section|act|scene|canto|letter|appendix|lecture|essay))(\s+)([IVXLCDM]+)\b"#)

    private static func romanAfterKeywords(_ s: String) -> String {
        let ns = s as NSString
        var result = s
        // Replace from the end so earlier ranges stay valid.
        for match in keywordRoman.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let numeral = ns.substring(with: match.range(at: 3))
            guard let value = romanValue(numeral) else { continue }
            let replacement = ns.substring(with: match.range(at: 1)) + ns.substring(with: match.range(at: 2)) + "\(value)"
            result = (result as NSString).replacingCharacters(in: match.range, with: replacement)
        }
        return result
    }

    private static let numberedHeading = try! NSRegularExpression(
        pattern: #"^\s*((?i:chapter|part|book|section)\s+)?(\d{1,3}|[IVXLC]+)(?:\s*[.:)]\s*(.*?))?\s*$"#)

    /// A heading's leading number: "6. Tails, You Win" → "6: Tails, You Win"; for the chapter title
    /// "Chapter 6: Tails, You Win", and "6" alone → "Chapter 6". A number with words after it and no mark
    /// ("7 Habits") is part of the title and is left alone.
    private static func headingNumber(_ s: String, isTitle: Bool) -> String {
        let ns = s as NSString
        guard let m = numberedHeading.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else {
            return s
        }
        func group(_ i: Int) -> String? {
            m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i))
        }
        guard let raw = group(2) else { return s }
        let number: Int
        if let n = Int(raw) { number = n } else if raw.count > 1 || "IVX".contains(raw), let n = romanValue(raw), n <= 100 {
            // "C. Glossary" and "L." are appendix letters, not 100 and 50.
            number = n
        } else { return s }
        let lead = group(1).map { $0.trimmingCharacters(in: .whitespaces) + " " } ?? (isTitle ? "Chapter " : "")
        let rest = group(3)?.trimmingCharacters(in: .whitespaces) ?? ""
        return rest.isEmpty ? "\(lead)\(number)" : "\(lead)\(number): \(rest)"
    }

    /// "IV" or "IV." alone (a numbered heading) → "4".
    private static func romanHeading(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix(".") { t.removeLast() }
        return romanValue(t).map { "\($0)" }
    }

    /// Value of a canonical uppercase Roman numeral (1...3999), else nil.
    static func romanValue(_ s: String) -> Int? {
        let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        guard !s.isEmpty, s.count <= 15 else { return nil }
        var total = 0
        let digits = s.compactMap { values[$0] }
        guard digits.count == s.count else { return nil }
        for (i, v) in digits.enumerated() {
            if i + 1 < digits.count, v < digits[i + 1] { total -= v } else { total += v }
        }
        guard (1...3999).contains(total), romanString(total) == s else { return nil }
        return total
    }

    private static func romanString(_ n: Int) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, out = ""
        for (value, symbol) in table { while n >= value { out += symbol; n -= value } }
        return out
    }

    // MARK: - Case

    /// At least 4 cased letters and 80% of them uppercase.
    static func isMostlyUppercase(_ s: String) -> Bool {
        var upper = 0, lower = 0
        for ch in s where ch.isLetter && ch.isCased {
            if ch.isUppercase { upper += 1 } else { lower += 1 }
        }
        return upper + lower >= 4 && Double(upper) >= 0.8 * Double(upper + lower)
    }

    private static let minorWords: Set<String> = ["a", "an", "the", "and", "or", "of", "in", "on", "to", "for",
                                                   "at", "by", "with", "from"]

    private static func titleCase(_ s: String) -> String {
        var first = true
        return s.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let lower = word.lowercased()
            defer { if word.contains(where: \.isLetter) { first = false } }
            if !first, minorWords.contains(lower) { return lower }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ")
    }

    // MARK: - Tidy

    private static let tidyRules: [Rule] = [
        Rule(#"\s+"#, " "),
        Rule(#"\s+([,.;:!?…])"#, "$1"),
        Rule(#",(?:\s*,)+"#, ","),
        Rule(#",\s*([.;:!?…])"#, "$1"),
        Rule(#"^[\s,;:]+"#, ""),
    ]

    private static func tidy(_ s: String) -> String {
        var s = s
        for rule in tidyRules { s = rule.apply(s) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
