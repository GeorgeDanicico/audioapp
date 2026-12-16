import Foundation

/// Rewrites a paragraph for the ear just before it is spoken. The stored, displayed text is never changed.
///
/// Rules, in order: citation marks are dropped; `&` becomes "and"; common abbreviations are spelled out;
/// number ranges ("1914–1918") read "to"; dashes become a comma pause; "..." becomes an ellipsis; Roman
/// numerals after Chapter/Book/Part/... (and a heading that is only a numeral) become digits, except the pronoun
/// in "the letter I wrote"; a middle initial
/// loses its period ("Jesse L. Livermore"), so Kokoro does not end the sentence there; an opening single
/// quote becomes `'`, so Kokoro does not glue the quoted word to the one before ("an ‘edge’"); "$20k" (also
/// M/B, £ and €) becomes "20 thousand dollars"; "read" after have/was/... is respelled so it is said as the past
/// participle, and the verb "live"/"lives" as "liv"/"livs" (`respellLive`; Kokoro knows only the adjective
/// /laɪv/); a heading's leading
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
    public static let version = 6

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
        s = respellLive(s)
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
        // A heteronym a neighbor decides: the past participle "read" ("live" is `respellLive`).
        Rule(#"\b((?:have|has|had|having|was|were|been|being|is|are|be)\s+)read\b"#, "$1red",
             options: .caseInsensitive),
        // Ranges before dashes, so "1914–1918" reads "1914 to 1918".
        // En dash only: hyphens between digits are often dates or codes ("2023-05-01").
        Rule(#"(\d)\s*–\s*(\d)"#, "$1 to $2"),
        // Dashes as a short pause.
        Rule(#"\s*(?:—|―|--)\s*"#, ", "),
        Rule(#"\s+–\s+"#, ", "),
        Rule(#"\.\s?\.\s?\."#, "…"),
    ]

    // MARK: - live / lives

    /// "live" or "lives" as a whole word; a hyphenated compound ("live-action") is left alone.
    private static let liveWord = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\-'’])(lives|live)(?![\p{L}\-'’])"#, options: .caseInsensitive)
    /// Up to two words right before the end of a text, separated by spaces only.
    private static let wordsBefore = try! NSRegularExpression(
        pattern: #"(?:(\p{L}+(?:['’]\p{L}+)?)\s+)?(\p{L}+(?:['’]\p{L}+)?)\s+$"#)
    /// Up to two words right after the start of a text, separated by spaces only.
    private static let wordsAfter = try! NSRegularExpression(pattern: #"^\s+(\p{L}+)(?:\s+(\p{L}+))?"#)

    /// Nouns the adjective "live" (/laɪv/) comes before: "live music", "a live audience".
    private static let liveAdjectiveNouns: Set<String> = [
        "music", "broadcast", "broadcasts", "broadcasting", "audience", "audiences", "show", "shows", "performance",
        "performances", "concert", "concerts", "tv", "television", "radio", "stream", "streams", "streaming", "event",
        "events", "feed", "feeds", "coverage", "footage", "recording", "recordings", "album", "albums", "version",
        "versions", "wire", "wires", "ammunition", "ammo", "round", "rounds", "bait", "animal", "animals", "cattle",
        "coal", "coals", "action", "chat", "demo", "demos", "video", "videos", "session", "sessions", "band", "bands",
        "theater", "theatre", "telecast", "game", "games", "match", "matches", "update", "updates", "blog", "interview",
        "interviews", "studio", "data", "site", "sites", "environment", "system", "systems", "trading", "account",
        "accounts", "birth", "births", "vaccine", "vaccines", "virus", "culture", "cultures", "grenade", "grenades",
        "fire", "target", "targets", "electricity", "current", "cell", "cells", "specimen", "specimens", "oak",
        "oaks", "lobster", "lobsters", "fish", "entertainment", "sports", "sport", "news", "report", "reports",
        "reporting", "tour", "tours", "q", "webinar", "webinars", "auction", "auctions", "price", "prices", "quote",
        "quotes", "market", "markets", "wallpaper", "photo", "photos", "preview", "previews", "edition", "debate",
        "debates", "commentary", "transmission", "camera", "cameras", "mic", "microphone",
    ]
    /// Words before the adjective "live": "it is live", "we went live", "streamed live", "real live".
    private static let liveAdjectiveBefore: Set<String> = [
        "is", "are", "was", "were", "be", "been", "being", "am", "isn't", "aren't", "wasn't", "weren't", "isn’t",
        "aren’t", "wasn’t", "weren’t", "go", "goes", "went", "gone", "going", "stay", "stays", "stayed", "staying",
        "broadcast", "broadcasts", "broadcasting", "aired", "airs", "airing", "streamed", "streams", "televised",
        "performed", "performs", "performing", "played", "plays", "playing", "sung", "sang", "sings", "filmed",
        "recorded", "shown", "appear", "appears", "appeared", "appearing", "real", "watch", "watched", "watching",
        "saw", "seen", "heard",
    ]
    /// Verbs of watching that take "it live", "them live": "see it live".
    private static let liveWatchVerbs: Set<String> = ["see", "saw", "seen", "watch", "watched", "watching", "hear",
                                                      "heard", "catch", "caught", "seeing", "hearing"]
    private static let liveWatchObjects: Set<String> = ["it", "them", "him", "her", "this", "that", "us", "me", "you"]
    /// Words after which "lives" is the verb: "he lives", "those who live".
    private static let livesSubjects: Set<String> = [
        "he", "she", "it", "who", "that", "which", "one", "someone", "somebody", "everyone", "everybody", "anyone",
        "anybody", "nobody", "noone", "each", "family", "person", "man", "woman", "nobody", "whoever",
    ]
    /// Words after which "lives" is the noun: "their lives in", "many lives", "with lives at stake".
    private static let livesNounBefore: Set<String> = [
        "the", "their", "our", "my", "your", "his", "her", "its", "these", "those", "many", "few", "more", "most",
        "all", "both", "two", "three", "four", "five", "ten", "hundred", "hundreds", "thousand", "thousands",
        "million", "millions", "lost", "saved", "whose", "other", "own", "different", "whole", "entire", "past",
        "personal", "private", "daily", "real", "of", "for", "to", "in", "on", "with", "into", "about", "save",
        "change", "nine", "two", "several", "some", "such", "and", "or", "but", "than",
    ]
    /// Adverbs that may stand between a subject and the verb "lives": "he now lives", "she still lives".
    private static let livesAdverbs: Set<String> = [
        "now", "still", "never", "always", "only", "also", "truly", "really", "just", "yet", "ever", "rarely",
        "seldom", "often", "usually", "sometimes", "simply", "barely", "hardly", "merely", "actually", "currently",
    ]
    /// Words after "nor lives" that make it the verb with the subject left out: "nor lives any other".
    private static let livesVerbAfterNor: Set<String> = [
        "any", "a", "an", "the", "another", "this", "that", "well", "long", "forever", "alone", "so",
    ]
    /// Words after "lives" that make it the verb when a name is the subject: "Jane lives in Ohio".
    private static let livesVerbAfter: Set<String> = [
        "in", "on", "at", "with", "near", "alone", "here", "there", "nearby", "abroad", "together", "next", "off",
        "upstairs", "downstairs", "across", "outside", "among", "beside", "happily", "comfortably", "frugally",
        "modestly", "simply", "below", "within", "beyond", "like", "by", "paycheck", "just", "only", "now",
    ]

    /// The verb "live" (/lɪv/) and "lives" (/lɪvz/) respelled "liv" and "livs", which `KokoroPronunciations`
    /// pins: Kokoro's lexicon has only the adjective /laɪv/ and the noun /laɪvz/. "live" is the verb unless a
    /// neighbor marks the adjective ("live music", "we are live", "streamed live", "see it live"); "lives"
    /// is the noun unless a subject comes before it ("he lives", "who lives"), also with an adverb between
    /// ("he now lives"), a name does and a place or manner word follows ("Jane lives in Ohio"), or "nor" does
    /// and an object follows ("nor lives any other"). Only words joined by spaces count, so a sentence or a chunk
    /// is respelled the same as inside its paragraph.
    static func respellLive(_ s: String) -> String {
        let ns = s as NSString
        var result = s
        for match in liveWord.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: match.range)
            let before = ns.substring(to: match.range.location)
            let after = ns.substring(from: match.range.location + match.range.length)
            let b = before as NSString, a = after as NSString
            var prev: String?, prevPrev: String?, next: String?, nextNext: String?
            if let m = wordsBefore.firstMatch(in: before, range: NSRange(location: 0, length: b.length)) {
                prev = b.substring(with: m.range(at: 2))
                if m.range(at: 1).location != NSNotFound { prevPrev = b.substring(with: m.range(at: 1)).lowercased() }
            }
            if let m = wordsAfter.firstMatch(in: after, range: NSRange(location: 0, length: a.length)) {
                next = a.substring(with: m.range(at: 1)).lowercased()
                if m.range(at: 2).location != NSNotFound { nextNext = a.substring(with: m.range(at: 2)).lowercased() }
            }
            let isVerb = word.lowercased() == "live"
                ? isVerbLive(prev: prev?.lowercased(), prevPrev: prevPrev, next: next, nextNext: nextNext)
                : isVerbLives(prev: prev, prevPrev: prevPrev, next: next)
            guard isVerb else { continue }
            let spelled = word.lowercased() == "live" ? "liv" : "livs"
            let cased = word == word.uppercased() ? spelled.uppercased()
                : (word.first?.isUppercase == true ? spelled.prefix(1).uppercased() + spelled.dropFirst() : spelled)
            result = (result as NSString).replacingCharacters(in: match.range, with: cased)
        }
        return result
    }

    private static func isVerbLive(prev: String?, prevPrev: String?, next: String?, nextNext: String?) -> Bool {
        if let next, liveAdjectiveNouns.contains(next) { return false }
        if next == "on", let nextNext, ["air", "stage", "television", "tv", "camera", "radio"].contains(nextNext) {
            return false
        }
        guard let prev else { return true }
        if liveAdjectiveBefore.contains(prev) { return false }
        // "it's live", "we're live", "they’re live".
        if ["'s", "’s", "'re", "’re", "'m", "’m"].contains(where: { prev.hasSuffix($0) }) { return false }
        if liveWatchObjects.contains(prev), let prevPrev, liveWatchVerbs.contains(prevPrev) { return false }
        return true
    }

    private static func isVerbLives(prev: String?, prevPrev: String?, next: String?) -> Bool {
        guard let prev else { return false }
        let lower = prev.lowercased()
        if livesSubjects.contains(lower) { return true }
        // "which he now lives"; "the only lives" stays the noun, because "the" is no subject.
        if livesAdverbs.contains(lower), let prevPrev, livesSubjects.contains(prevPrev) { return true }
        // "nor lives any other": the subject is left out. "nor lives were lost" stays the noun.
        if lower == "nor", let next, livesVerbAfterNor.contains(next) { return true }
        if livesNounBefore.contains(lower) || lower.hasSuffix("ing") || lower.hasSuffix("'s") || lower.hasSuffix("’s")
            || lower.hasSuffix("s'") || lower.hasSuffix("s’") { return false }
        // A name as the subject: "Jane lives in Ohio". After a lowercase word ("austere lives with") it is the noun.
        if prev.first?.isUppercase == true, let next, livesVerbAfter.contains(next) { return true }
        return false
    }

    private static let keywordRoman = try! NSRegularExpression(
        pattern: #"\b((?i:chapter|book|part|volume|section|act|scene|canto|letter|appendix|lecture|essay))(\s+)([IVXLCDM]+)\b"#)

    private static func romanAfterKeywords(_ s: String) -> String {
        let ns = s as NSString
        var result = s
        // Replace from the end so earlier ranges stay valid.
        for match in keywordRoman.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let numeral = ns.substring(with: match.range(at: 3))
            guard let value = romanValue(numeral) else { continue }
            if numeral == "I", isPronoun(after: match, in: ns) { continue }
            let replacement = ns.substring(with: match.range(at: 1)) + ns.substring(with: match.range(at: 2)) + "\(value)"
            result = (result as NSString).replacingCharacters(in: match.range, with: replacement)
        }
        return result
    }

    /// Words that, after "chapter I", point to the numeral ("see chapter I for details"), not the pronoun.
    private static let numeralFollowers: Set<String> = ["of", "for", "and", "or", "in", "on", "to", "at", "by",
                                                        "with", "from", "through", "above", "below"]

    /// A lone "I" after a keyword that is the pronoun: "the letter I wrote", "the book I'd read". It is the
    /// pronoun when a contraction follows, or when the keyword is lowercase (a numeral's division is written
    /// "Letter I") and a lowercase word other than a preposition follows. "Chapter I describes" stays a numeral.
    private static func isPronoun(after match: NSTextCheckingResult, in ns: NSString) -> Bool {
        let end = match.range.location + match.range.length
        let rest = ns.substring(from: end)
        if rest.hasPrefix("'") || rest.hasPrefix("’") { return true }
        guard let keywordFirst = ns.substring(with: match.range(at: 1)).first, keywordFirst.isLowercase,
              rest.first?.isWhitespace == true else { return false }
        let next = rest.drop(while: \.isWhitespace).prefix(while: \.isLetter)
        guard let first = next.first, first.isLowercase else { return false }
        return !numeralFollowers.contains(String(next))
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
