import Foundation
import Testing
@testable import AudiobookCore

@Suite("PositionMapper")
struct PositionMapperTests {
    let chapter = UUID()

    func timings(voice: String = "A", duration: Double = 20, starts: [Double] = [1, 4, 9, 15]) -> ChapterTimings {
        // Chapter-wide indexes start at 10 to prove they are not array positions.
        ChapterTimings(chapterID: chapter, voiceIdentifier: voice, duration: duration,
                       sentences: starts.enumerated().map { SentenceTiming(index: 10 + $0.offset, startSeconds: $0.element) })
    }

    @Test("position(at:) table", arguments: [
        (0.0, 0, 0.0),       // before the first sentence
        (0.5, 0, 0.0),
        (1.0, 10, 0.0),      // exactly on a start
        (2.5, 10, 1.5),      // inside a sentence
        (4.0, 11, 0.0),
        (8.99, 11, 4.99),    // between sentences
        (15.0, 13, 0.0),
        (19.0, 13, 4.0),     // after the last start
        (20.0, 13, 5.0),     // at the duration
        (99.0, 13, 5.0),     // past the duration: clamped
        (-3.0, 0, 0.0),      // negative
    ])
    func positionTable(seconds: Double, index: Int, offset: Double) {
        let p = PositionMapper.position(at: seconds, timings: timings())
        #expect(p.chapterID == chapter)
        #expect(p.sentenceIndex == index)
        #expect(abs(p.secondsIntoSentence - offset) < 1e-9)
    }

    @Test("Empty timings give sentence 0, offset 0")
    func emptyTimings() {
        let empty = ChapterTimings(chapterID: chapter, voiceIdentifier: "A", duration: 10, sentences: [])
        let p = PositionMapper.position(at: 5, timings: empty)
        #expect(p.sentenceIndex == 0 && p.secondsIntoSentence == 0)
    }

    @Test("savedAt is passed through")
    func savedAt() {
        let date = Date(timeIntervalSince1970: 1234)
        #expect(PositionMapper.position(at: 2, timings: timings(), savedAt: date).savedAt == date)
    }

    @Test("seconds(for:) table", arguments: [
        (10, 0.0, 1.0),
        (10, 1.5, 2.5),
        (11, 0.0, 4.0),
        (13, 2.0, 17.0),
        (13, 100.0, 20.0),   // clamped to duration
        (10, -2.0, 1.0),     // negative offset treated as 0
    ])
    func secondsTable(index: Int, offset: Double, expected: Double) {
        let p = PlaybackPosition(chapterID: chapter, sentenceIndex: index, secondsIntoSentence: offset)
        #expect(abs(PositionMapper.seconds(for: p, timings: timings()) - expected) < 1e-9)
    }

    @Test("Offset past the sentence stays before the next sentence")
    func clampedBeforeNext() {
        let p = PlaybackPosition(chapterID: chapter, sentenceIndex: 10, secondsIntoSentence: 50)
        let s = PositionMapper.seconds(for: p, timings: timings())
        #expect(s < 4.0 && s > 3.99)
        #expect(PositionMapper.position(at: s, timings: timings()).sentenceIndex == 10)
    }

    @Test("Unknown sentence index uses the nearest one")
    func unknownIndex() {
        let t = timings()
        let high = PlaybackPosition(chapterID: chapter, sentenceIndex: 500)
        #expect(PositionMapper.seconds(for: high, timings: t) == 15.0)
        let low = PlaybackPosition(chapterID: chapter, sentenceIndex: 2)
        #expect(PositionMapper.seconds(for: low, timings: t) == 1.0)
    }

    @Test("Empty timings: seconds clamped to the duration")
    func emptySeconds() {
        let empty = ChapterTimings(chapterID: chapter, voiceIdentifier: "A", duration: 10, sentences: [])
        #expect(PositionMapper.seconds(for: PlaybackPosition(chapterID: chapter, secondsIntoSentence: 4), timings: empty) == 4)
        #expect(PositionMapper.seconds(for: PlaybackPosition(chapterID: chapter, secondsIntoSentence: 40), timings: empty) == 10)
    }

    @Test("Round trip seconds to position to seconds", arguments: [0.0, 0.7, 1.0, 3.33, 4.0, 8.5, 12.0, 15.0, 19.9, 20.0])
    func roundTrip(seconds: Double) {
        let t = timings()
        let back = PositionMapper.seconds(for: PositionMapper.position(at: seconds, timings: t), timings: t)
        // Before the first sentence the position is sentence 0 offset 0, which maps to the first start.
        let expected = seconds < 1.0 ? 1.0 : seconds
        #expect(abs(back - expected) < 0.01)
    }

    @Test("A voice change keeps the sentence")
    func voiceChange() {
        let a = timings(voice: "A")
        let b = timings(voice: "B", duration: 30, starts: [2, 7, 14, 22])
        let p = PositionMapper.position(at: 5.0, timings: a)   // sentence 11, 1 s in
        #expect(p.sentenceIndex == 11)
        let seconds = PositionMapper.seconds(for: p, timings: b)
        #expect(abs(seconds - 8.0) < 1e-9)
        #expect(PositionMapper.position(at: seconds, timings: b).sentenceIndex == 11)
    }

    @Test("loadTimings reads the render store's file, nil when missing or corrupt")
    func loadTimings() throws {
        let books = FileManager.default.temporaryDirectory.appendingPathComponent("pm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: books) }
        let book = UUID()
        #expect(PositionMapper.loadTimings(booksDirectory: books, bookID: book, chapterID: chapter) == nil)

        let dir = books.appendingPathComponent(book.uuidString).appendingPathComponent("timings")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(chapter.uuidString).json")
        let t = timings()
        try JSONEncoder().encode(t).write(to: file)
        #expect(PositionMapper.loadTimings(booksDirectory: books, bookID: book, chapterID: chapter) == t)

        try Data("not json".utf8).write(to: file)
        #expect(PositionMapper.loadTimings(booksDirectory: books, bookID: book, chapterID: chapter) == nil)
    }

    /// Sentence 10 at 1 s with words at 1.5 and 2.5 s; sentence 11 at 4 s without words; sentence 12 at 6 s
    /// with an empty word list.
    func wordTimings(cleanerVersion: Int? = TextCleaner.version) -> ChapterTimings {
        ChapterTimings(chapterID: chapter, voiceIdentifier: "A", duration: 10, sentences: [
            SentenceTiming(index: 10, startSeconds: 1, words: [WordTiming(location: 0, length: 3, startSeconds: 1.5),
                                                               WordTiming(location: 4, length: 5, startSeconds: 2.5)]),
            SentenceTiming(index: 11, startSeconds: 4),
            SentenceTiming(index: 12, startSeconds: 6, words: []),
        ], cleanerVersion: cleanerVersion)
    }

    @Test("highlight(at:) table", arguments: [
        (-1.0, nil, nil),                        // negative
        (0.99, nil, nil),                        // before the first sentence
        (1.0, 10, nil),                          // before the sentence's first word
        (1.5, 10, NSRange(location: 0, length: 3)),   // a word's exact start
        (2.49, 10, NSRange(location: 0, length: 3)),  // between words
        (2.5, 10, NSRange(location: 4, length: 5)),
        (3.99, 10, NSRange(location: 4, length: 5)),  // the last word, until the next sentence
        (4.0, 11, nil),                          // a sentence without words
        (7.0, 12, nil),                          // a sentence where nothing matched
        (99.0, 12, nil),                         // past the duration
    ] as [(Double, Int?, NSRange?)])
    func highlightTable(seconds: Double, index: Int?, word: NSRange?) {
        let expected = index.map { ReadAlongHighlight(sentenceIndex: $0, word: word) }
        #expect(PositionMapper.highlight(at: seconds, timings: wordTimings()) == expected)
    }

    @Test("Word ranges from another cleaner version give the sentence only", arguments: [
        TextCleaner.version - 1, TextCleaner.version + 1, nil,
    ] as [Int?])
    func highlightOtherCleanerVersion(version: Int?) {
        #expect(PositionMapper.highlight(at: 3, timings: wordTimings(cleanerVersion: version))
            == ReadAlongHighlight(sentenceIndex: 10))
    }

    @Test("Empty timings highlight nothing")
    func highlightEmptyTimings() {
        let empty = ChapterTimings(chapterID: chapter, voiceIdentifier: "A", duration: 10, sentences: [],
                                   cleanerVersion: TextCleaner.version)
        #expect(PositionMapper.highlight(at: 5, timings: empty) == nil)
    }

    @Test("Timings saved before words were timed still decode and highlight the sentence")
    func highlightOldTimings() throws {
        let json = """
            {"chapterID": "\(chapter.uuidString)", "voiceIdentifier": "A", "duration": 10,
             "sentences": [{"index": 0, "startSeconds": 1}, {"index": 1, "startSeconds": 4}]}
            """
        let old = try JSONDecoder().decode(ChapterTimings.self, from: Data(json.utf8))
        #expect(old.cleanerVersion == nil)
        #expect(PositionMapper.highlight(at: 5, timings: old) == ReadAlongHighlight(sentenceIndex: 1))
    }

    @Test("seconds(ofSentence:offset:) table", arguments: [
        (10, 0, 1.5),    // first word
        (10, 2, 1.5),    // inside it
        (10, 4, 2.5),    // second word
        (10, 99, 2.5),   // past the text
        (10, -1, 1.0),   // before every word: the sentence
        (11, 5, 4.0),    // no words: the sentence
        (12, 5, 6.0),    // an empty word list
        (13, 0, nil),    // unknown sentence
    ] as [(Int, Int, Double?)])
    func secondsOfWord(index: Int, offset: Int, expected: Double?) {
        #expect(PositionMapper.seconds(ofSentence: index, offset: offset, timings: wordTimings()) == expected)
    }

    @Test("Word times from another cleaner version seek to the sentence")
    func secondsOfWordOtherCleanerVersion() {
        #expect(PositionMapper.seconds(ofSentence: 10, offset: 4, timings: wordTimings(cleanerVersion: nil)) == 1)
    }
}
