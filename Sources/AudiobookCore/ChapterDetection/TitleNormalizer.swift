import Foundation

/// Reduces a chapter or contents title to a comparable form for matching: lowercase, accents folded,
/// typographic quotes and dashes normalized, ligatures expanded, "&" as "and", a leading
/// "Chapter 3" / "Part II" / "Book one" or bare "1." / "12 —" number dropped (unless that would leave
/// nothing), punctuation removed and whitespace collapsed. Pure.
enum TitleNormalizer {
    static func normalize(_ s: String) -> String {
        let words = tokenize(s)
        let stripped = dropLeadingNumber(words)
        return (stripped.isEmpty ? words : stripped).joined(separator: " ")
    }

    /// True when normalizing drops a leading label ("Chapter 3:", "Part Two:", "12 ", "3.") and text
    /// remains after it. A label alone ("Part Two") is not counted. Pure.
    static func hasLeadingLabel(_ s: String) -> Bool {
        let words = tokenize(s)
        let stripped = dropLeadingNumber(words)
        return stripped.count < words.count && !stripped.isEmpty
    }

    /// True when the text is only a chapter label: "CHAPTER 3", "Part Two", "12", "IV".
    static func isLabelOnly(_ s: String) -> Bool {
        let words = tokenize(s)
        if words.count == 1 {
            return (isDigit(words[0]) && words[0].count <= 3) || romanValue(words[0]) != nil
        }
        return !words.isEmpty && dropLeadingNumber(words).isEmpty
    }

    /// Lowercases, folds text, then splits on whitespace and keeps only letters and digits per word.
    private static func tokenize(_ s: String) -> [String] {
        var text = ""
        for ch in s.lowercased().folding(options: .diacriticInsensitive, locale: nil) {
            switch ch {
            case "&": text += " and "
            case "ﬁ": text += "fi"
            case "ﬂ": text += "fl"
            case "ﬀ": text += "ff"
            case "ﬃ": text += "ffi"
            case "ﬄ": text += "ffl"
            case "‘", "’", "ʼ": continue                 // deleted: "Don’t" becomes "dont"
            case "“", "”", "„", "«", "»", "\"", "'": continue  // deleted, as above
            case "-", "‐", "‑", "‒", "–", "—", "−": text += " "  // keeps "Twenty-One" as two words
            default:
                if ch.isLetter || ch.isNumber || ch.isWhitespace {
                    text.append(ch)
                } else {
                    text += " "  // any other punctuation separates words: "and/or" becomes "and or"
                }
            }
        }
        return text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Drops "chapter/part/book/section/chap./ch." plus a number, or a bare 1–3 digit number followed
    /// by more words. Returns the input unchanged when no prefix applies.
    private static func dropLeadingNumber(_ words: [String]) -> [String] {
        if words.count >= 2, prefixWords.contains(words[0]),
           let length = numberLength(in: words, at: 1) {
            return Array(words[(1 + length)...])
        }
        if words.count >= 2, words[0].count <= 3, isDigit(words[0]) {
            return Array(words.dropFirst())
        }
        return words
    }

    private static let prefixWords: Set<String> = ["chapter", "chap", "ch", "part", "book", "section"]

    private static let unitWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    private static let cardinalWords: Set<String> = Set(unitWords.keys).union([
        "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty", "thirty", "forty", "fifty",
    ])
    private static let tensWords: Set<String> = ["twenty", "thirty", "forty", "fifty"]
    private static let ordinalWords: Set<String> = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
    ]

    /// Number of words forming a number (Arabic, Roman, cardinal or simple ordinal, or a tens word
    /// followed by a unit such as "twenty one") starting at `index`, or nil.
    private static func numberLength(in words: [String], at index: Int) -> Int? {
        guard index < words.count else { return nil }
        let word = words[index]
        if tensWords.contains(word), index + 1 < words.count, unitWords[words[index + 1]] != nil {
            return 2
        }
        if isDigit(word) || romanValue(word) != nil
            || cardinalWords.contains(word) || ordinalWords.contains(word) {
            return 1
        }
        return nil
    }

    /// True for a non-empty word made only of ASCII digits.
    private static func isDigit(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { ("0"..."9").contains($0) }
    }

    /// Value of a canonical lowercase Roman numeral ("ii", "xii", "iv"), or nil. "mild" is rejected.
    private static func romanValue(_ word: String) -> Int? {
        let digits: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        var total = 0
        var previous = 0
        for ch in word.reversed() {
            guard let value = digits[ch] else { return nil }
            if value < previous {
                total -= value
            } else {
                total += value
                previous = value
            }
        }
        guard total > 0, toRoman(total) == word else { return nil }
        return total
    }

    private static func toRoman(_ value: Int) -> String {
        let table: [(Int, String)] = [
            (1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
            (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i"),
        ]
        var remaining = value
        var result = ""
        for (amount, symbol) in table {
            while remaining >= amount {
                result += symbol
                remaining -= amount
            }
        }
        return result
    }
}
