import Foundation

/// Gives the displayed words the times of the spoken ones. The two differ where the text was rewritten for the ear
/// ("$20k" → "twenty thousand dollars"), so they are compared like two versions of a text: equal words pair up, and
/// what lies between two pairs belongs together.
enum WordAligner {
    /// A word as the voice said it.
    struct SpokenWord: Sendable, Hashable {
        var text: String
        var startSeconds: Double
    }

    /// The word timings of each sentence, ordered and without overlaps. A displayed word that was not spoken gets
    /// none. `spoken` is in speaking order; `expand` gives the spoken words of a displayed one with a number or "&"
    /// in it ("1,250" → "one", "thousand", …), so that an "and" inside it is not taken for one in the text.
    static func align(sentences: [String], spoken: [SpokenWord], expand: (String) -> [String]) -> [[WordTiming]] {
        let shown = sentences.indices.flatMap { words(in: sentences[$0], sentence: $0, expand: expand) }
        let said = spoken.map { (key: key($0.text), start: $0.startSeconds) }.filter { !$0.key.isEmpty }

        var removed = Set<Int>(), inserted = Set<Int>()
        for change in said.map(\.key).difference(from: shown.map(\.key)) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var timings = [[WordTiming]](repeating: [], count: sentences.count)
        var latest = -Double.infinity
        /// Times the tokens of a run of shown words, up to the end of the first one's sentence.
        func add(_ run: Range<Int>, at start: Double) {
            let first = shown[run.lowerBound]
            let last = shown[run].last { $0.sentence == first.sentence } ?? first
            let end = last.range.upperBound
            latest = max(latest, start)
            if let previous = timings[first.sentence].last,
               previous.location + previous.length > first.range.lowerBound {
                // More words of a token that already has its time.
                timings[first.sentence][timings[first.sentence].count - 1].length = end - previous.location
            } else {
                timings[first.sentence].append(WordTiming(location: first.range.lowerBound,
                                                          length: end - first.range.lowerBound, startSeconds: latest))
            }
        }

        var d = 0, s = 0
        while d < shown.count {
            let start = d, saidStart = s
            while removed.contains(d) { d += 1 }
            while inserted.contains(s) { s += 1 }
            if d > start, s > saidStart { add(start..<d, at: said[saidStart].start) }
            // The word both have.
            if d < shown.count {
                add(d..<d + 1, at: said[s].start)
                d += 1
                s += 1
            }
        }
        return timings
    }

    /// One word to compare. A token with a number or "&" in it can give several, all with the token's range.
    private struct Word {
        var key: String
        var sentence: Int
        /// UTF-16 range of the token in its sentence.
        var range: Range<Int>
    }

    private static func words(in text: String, sentence: Int, expand: (String) -> [String]) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).flatMap { token in
            let range = token.startIndex.utf16Offset(in: text)..<token.endIndex.utf16Offset(in: text)
            let forms = token.contains { $0.isNumber || $0 == "&" } ? expand(String(token)) : [String(token)]
            return forms.map(key).filter { !$0.isEmpty }.map { Word(key: $0, sentence: sentence, range: range) }
        }
    }

    /// What is compared: letters and numbers, without case and accents.
    private static func key(_ text: String) -> String {
        text.filter { $0.isLetter || $0.isNumber }
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
