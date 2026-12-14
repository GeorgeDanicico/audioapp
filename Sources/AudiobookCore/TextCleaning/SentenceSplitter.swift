import Foundation
import NaturalLanguage

/// Step 7: paragraphs to sentences (NLTokenizer plus an abbreviation guard) and speech chunks.
///
/// Sentences are the units that are spoken and highlighted, so their text is exactly the paragraph text
/// (trimmed). Chunks are the pieces handed to the synthesizer; joined with single spaces they reproduce the
/// sentence text exactly.
public struct SentenceSplitter: Sendable {
    /// Sentences longer than this many characters are cut into chunks.
    public static let maxChunkLength = 200
    /// Preferred minimum chunk length when a cut is chosen.
    public static let minChunkLength = 80

    /// Tokens (lowercased, with their final period) after which NLTokenizer's sentence break is undone.
    public static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "st.", "prof.", "sr.", "jr.", "mt.",
        "e.g.", "i.e.", "vs.", "cf.", "etc.",
        "p.", "pp.", "no.", "fig.", "figs.",
    ]
    /// Abbreviations that only continue the sentence when a number follows ("p. 12", "No. 5").
    static let needsNumberAfter: Set<String> = ["p.", "pp.", "no.", "fig.", "figs."]
    /// Abbreviations that may legitimately end a sentence: they continue it only before a lowercase word.
    static let needsLowercaseAfter: Set<String> = ["etc."]

    public let language: NLLanguage?

    public init(language: NLLanguage? = nil) { self.language = language }

    /// `startIndex` is the chapter-wide index of the first sentence of this paragraph.
    public func split(_ paragraph: DraftParagraph, startIndex: Int) -> CleanedParagraph {
        let texts: [String]
        if paragraph.isHeading {
            let t = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
            texts = [t.isEmpty ? paragraph.text : t]
        } else {
            texts = sentenceTexts(paragraph.text)
        }
        let sentences = texts.enumerated().map { offset, t in
            Sentence(index: startIndex + offset, text: t,
                     chunks: paragraph.isHeading ? [t] : Self.chunks(of: t))
        }
        return CleanedParagraph(text: paragraph.text, sentences: sentences, isHeading: paragraph.isHeading,
                                startsAfterHeading: paragraph.startsAfterHeading)
    }

    // MARK: Sentences

    func sentenceTexts(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        if let language { tokenizer.setLanguage(language) }
        var ranges: [Range<String.Index>] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            ranges.append(r)
            return true
        }
        // Merge across false breaks.
        var merged: [Range<String.Index>] = []
        for r in ranges {
            if let last = merged.last {
                let prev = text[last].trimmingCharacters(in: .whitespacesAndNewlines)
                let next = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
                if next.isEmpty { merged[merged.count - 1] = last.lowerBound..<r.upperBound; continue }
                if Self.endsWithContinuingAbbreviation(prev, next: next) || Self.isListNumber(prev)
                    || Self.continuesAfterQuote(prev, next: next) {
                    merged[merged.count - 1] = last.lowerBound..<r.upperBound
                    continue
                }
            }
            merged.append(r)
        }
        return merged.map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// A list number standing alone ("2." in "2. Low interest rates ..."): it belongs to the item that follows.
    static func isListNumber(_ prev: String) -> Bool {
        prev.count <= 4 && prev.hasSuffix(".") && prev.dropLast().count >= 1 && prev.dropLast().allSatisfy(\.isNumber)
    }

    /// A quoted question or exclamation followed by its speech tag ("“You want five hundred dollars?” the executive
    /// asked"), or an ellipsis followed by more of the same sentence: the next piece starts lowercase and continues it.
    static func continuesAfterQuote(_ prev: String, next: String) -> Bool {
        guard let first = next.first, first.isLowercase else { return false }
        var s = Substring(prev)
        guard let last = s.last else { return false }
        if last == "…" { return true }
        guard "”’\"'".contains(last) else { return false }
        s = s.dropLast()
        while let l = s.last, "”’\"'".contains(l) { s = s.dropLast() }
        guard let mark = s.last else { return false }
        return "?!…".contains(mark)
    }

    static func endsWithContinuingAbbreviation(_ prev: String, next: String) -> Bool {
        guard prev.hasSuffix("."), let nextFirst = next.first else { return false }
        var token = prev.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        // Drop opening quotes or brackets in front of the token.
        token = String(token.drop(while: { "\"“‘'([".contains($0) }))
        let lower = token.lowercased()
        if abbreviations.contains(lower) {
            if needsNumberAfter.contains(lower) { return nextFirst.isNumber }
            if needsLowercaseAfter.contains(lower) { return nextFirst.isLowercase }
            return true
        }
        // A single capital initial: "J." in "J. R. R. Tolkien".
        let chars = Array(token)
        if chars.count == 2, chars[1] == ".", chars[0].isUppercase, chars[0].isLetter {
            return nextFirst.isUppercase || nextFirst.isNumber
        }
        // Dotted initials before a name: "J.P. Morgan", "U.C. Berkeley". They can also end a sentence ("in the
        // U.S. The next"), so a common sentence opener after them still starts a new sentence.
        if chars.count >= 4, chars.count % 2 == 0,
           stride(from: 0, to: chars.count, by: 2).allSatisfy({ chars[$0].isUppercase && chars[$0].isLetter
               && chars[$0 + 1] == "." }) {
            guard nextFirst.isUppercase else { return false }
            let word = next.prefix(while: { $0.isLetter || $0 == "’" || $0 == "'" }).lowercased()
            return !sentenceOpeners.contains(word)
        }
        return false
    }

    /// Words that usually start a sentence; after dotted initials they mean the sentence ended there.
    static let sentenceOpeners: Set<String> = [
        "a", "an", "the", "i", "i’m", "i'm", "it", "it’s", "it's", "he", "she", "we", "they", "you", "this",
        "that", "these", "those", "there", "here", "but", "and", "or", "so", "yet", "if", "when", "while", "as",
        "in", "on", "at", "for", "from", "by", "with", "after", "before", "since", "then", "now", "what", "why",
        "how", "who", "where", "which", "his", "her", "their", "our", "my", "its", "one", "some", "most", "many",
        "all", "no", "not", "even", "still", "also", "yes", "of",
    ]

    // MARK: Chunks

    /// Cuts a long sentence at the best boundaries. Pieces joined with single spaces equal `sentence`.
    /// Cut points by preference: `;`, then `:`, a spaced dash (" — ", " – "), an ellipsis ("…", " . . .") or the
    /// space before "(", then `,`. A dash without spaces ("worth—please") is not a cut point, because the pieces
    /// could no longer be joined back with a space.
    static func chunks(of sentence: String) -> [String] {
        let chars = Array(sentence)
        guard chars.count > maxChunkLength else { return [sentence] }
        return cut(chars).map { String($0) }
    }

    private struct Candidate { var end: Int; var tier: Int; var protected: Bool }  // left piece = chars[..<end]

    private static func cut(_ chars: [Character]) -> [[Character]] {
        guard chars.count > maxChunkLength, let c = bestCut(chars) else { return [chars] }
        let left = Array(chars[..<c.end])
        let right = Array(chars[(c.end + 1)...])  // skip the single separating space
        return cut(left) + cut(right)
    }

    private static func bestCut(_ chars: [Character]) -> Candidate? {
        var candidates: [Candidate] = []
        var parenDepth = 0, curlyDepth = 0, straightOpen = false
        for i in chars.indices {
            let ch = chars[i]
            switch ch {
            case "(", "[": parenDepth += 1
            case ")", "]": parenDepth = max(0, parenDepth - 1)
            case "“": curlyDepth += 1
            case "”": curlyDepth = max(0, curlyDepth - 1)
            case "\"": straightOpen.toggle()
            default: break
            }
            // A cut before an opening parenthesis: the space before it is the separator ("... dollars (in 2020 ...").
            if ch == "(", i > 1, chars[i - 1] == " ", !chars[i - 2].isWhitespace, parenDepth == 1 {
                let inside = curlyDepth > 0 || straightOpen
                candidates.append(Candidate(end: i - 1, tier: 1, protected: inside))
                continue
            }
            let tier: Int
            switch ch {
            case ";": tier = 0
            case ":", "—", "–", "…": tier = 1
            // The last dot of a spaced ellipsis (" . . . "): a pause inside a sentence.
            case "." where i >= 4 && chars[i - 1] == " " && chars[i - 2] == "." && chars[i - 3] == " " && chars[i - 4] == ".": tier = 1
            case ",": tier = 2
            default: continue
            }
            // Exactly one plain space follows, then a non-space: the cut then reproduces the text.
            guard i > 0, i + 2 < chars.count, chars[i + 1] == " ", !chars[i + 2].isWhitespace else { continue }
            // A dash cuts only when spaced on both sides ("A — B", "A – B"); "1945–1980" and "worth—please" do not.
            if ch == "–" || ch == "—", chars[i - 1] != " " { continue }
            let inside = parenDepth > 0 || curlyDepth > 0 || straightOpen
            candidates.append(Candidate(end: i + 1, tier: tier, protected: inside))
        }
        guard !candidates.isEmpty else { return nil }
        let pool = candidates.contains { !$0.protected } ? candidates.filter { !$0.protected } : candidates
        let middle = Double(chars.count) / 2
        func distance(_ c: Candidate) -> Double { abs(Double(c.end) - middle) }
        func valid(_ c: Candidate) -> Bool {
            c.end >= minChunkLength && chars.count - c.end - 1 >= minChunkLength
        }
        for tier in 0...2 {
            let ok = pool.filter { $0.tier == tier && valid($0) }
            if let best = ok.min(by: { (distance($0), $0.end) < (distance($1), $1.end) }) { return best }
        }
        // No cut keeps both sides long enough: take the best tier available, nearest the middle.
        for tier in 0...2 {
            let any = pool.filter { $0.tier == tier }
            if let best = any.min(by: { (distance($0), $0.end) < (distance($1), $1.end) }) { return best }
        }
        return nil
    }
}
