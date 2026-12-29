import Foundation

/// What to highlight in the text at one moment of a chapter.
public struct ReadAlongHighlight: Sendable, Hashable {
    /// Chapter-wide `Sentence.index`.
    public var sentenceIndex: Int
    /// UTF-16 range of the current word in `Sentence.text`; nil when only the sentence should be highlighted.
    public var word: NSRange?

    public init(sentenceIndex: Int, word: NSRange? = nil) {
        self.sentenceIndex = sentenceIndex; self.word = word
    }
}

/// Converts between a time in a chapter file and a text position (sentence + offset), using the chapter's
/// `ChapterTimings`. Pure functions; no state.
public enum PositionMapper {
    /// The position at `seconds` in the chapter file: the last sentence whose start is ≤ `seconds` (binary search),
    /// with the offset into it (≥ 0). Before the first sentence (the spoken title), or with empty timings:
    /// sentence 0 with offset 0.
    public static func position(at seconds: Double, timings: ChapterTimings, savedAt: Date = Date()) -> PlaybackPosition {
        let sentences = timings.sentences
        guard !sentences.isEmpty else {
            return PlaybackPosition(chapterID: timings.chapterID, savedAt: savedAt)
        }
        let time = min(max(seconds, 0), max(timings.duration, 0))
        guard let sentence = lastStarted(sentences, at: time, start: \.startSeconds) else {
            return PlaybackPosition(chapterID: timings.chapterID, savedAt: savedAt)
        }
        return PlaybackPosition(chapterID: timings.chapterID, sentenceIndex: sentence.index,
                                secondsIntoSentence: max(0, time - sentence.startSeconds), savedAt: savedAt)
    }

    /// The sentence and word being spoken at `seconds` in the chapter file; nil before the first sentence and with
    /// empty timings. A word stays current until the next one starts. There is no word before the sentence's first
    /// one, without word times, or when the word ranges were made by another `TextCleaner.version`.
    public static func highlight(at seconds: Double, timings: ChapterTimings) -> ReadAlongHighlight? {
        guard let sentence = lastStarted(timings.sentences, at: seconds, start: \.startSeconds) else { return nil }
        var highlight = ReadAlongHighlight(sentenceIndex: sentence.index)
        if timings.cleanerVersion == TextCleaner.version,
           let word = lastStarted(sentence.words ?? [], at: seconds, start: \.startSeconds) {
            highlight.word = NSRange(location: word.location, length: word.length)
        }
        return highlight
    }

    /// The time in the chapter file for `position`: that sentence's start + offset, clamped so it stays before the
    /// next sentence's start and within `0...timings.duration`. If the sentence index is not in `timings` (the text
    /// changed), the nearest index is used; with empty timings, `secondsIntoSentence` clamped to the duration.
    public static func seconds(for position: PlaybackPosition, timings: ChapterTimings) -> Double {
        let duration = max(timings.duration, 0)
        let offset = max(position.secondsIntoSentence, 0)
        let sentences = timings.sentences
        guard !sentences.isEmpty else { return min(offset, duration) }

        // Exact index, else the nearest one (the earlier one on a tie).
        var best = 0
        for (i, sentence) in sentences.enumerated() {
            if sentence.index == position.sentenceIndex { best = i; break }
            let distance = abs(sentence.index - position.sentenceIndex)
            if distance < abs(sentences[best].index - position.sentenceIndex) { best = i }
        }
        var time = sentences[best].startSeconds + offset
        if best + 1 < sentences.count {
            let next = sentences[best + 1].startSeconds
            if time >= next { time = max(next.nextDown, sentences[best].startSeconds) }
        }
        return min(max(time, 0), duration)
    }

    /// When the word at `offset` (UTF-16, in the sentence's text) starts in the chapter file. Falls back to the start
    /// of the sentence without usable word times (see `highlight`); nil when the sentence is not in `timings`.
    public static func seconds(ofSentence index: Int, offset: Int, timings: ChapterTimings) -> Double? {
        guard let sentence = timings.sentences.first(where: { $0.index == index }) else { return nil }
        guard timings.cleanerVersion == TextCleaner.version,
              let word = sentence.words?.last(where: { $0.location <= offset }) else { return sentence.startSeconds }
        return word.startSeconds
    }

    /// The last of `items` (sorted by start) that starts at or before `time`, by binary search.
    private static func lastStarted<Item>(_ items: [Item], at time: Double, start: (Item) -> Double) -> Item? {
        var low = 0
        var high = items.count
        while low < high {
            let mid = (low + high) / 2
            if start(items[mid]) <= time { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? items[low - 1] : nil
    }

    /// Reads `Books/<bookID>/timings/<chapterID>.json`; nil when missing or unreadable.
    public static func loadTimings(booksDirectory: URL, bookID: UUID, chapterID: UUID) -> ChapterTimings? {
        JSONFile.readIfPresent(ChapterTimings.self,
                               from: RenderStore(booksDirectory: booksDirectory).timingsURL(bookID, chapterID: chapterID))
    }
}
