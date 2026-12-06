import Foundation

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
        // Binary search: the count of sentences that start at or before `time`.
        var low = 0
        var high = sentences.count
        while low < high {
            let mid = (low + high) / 2
            if sentences[mid].startSeconds <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else {
            return PlaybackPosition(chapterID: timings.chapterID, savedAt: savedAt)
        }
        let sentence = sentences[low - 1]
        return PlaybackPosition(chapterID: timings.chapterID, sentenceIndex: sentence.index,
                                secondsIntoSentence: max(0, time - sentence.startSeconds), savedAt: savedAt)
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

    /// Reads `Books/<bookID>/timings/<chapterID>.json`; nil when missing or unreadable.
    public static func loadTimings(booksDirectory: URL, bookID: UUID, chapterID: UUID) -> ChapterTimings? {
        let url = booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("timings", isDirectory: true)
            .appendingPathComponent("\(chapterID.uuidString).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ChapterTimings.self, from: data)
    }
}
