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
}
