import Foundation

// Phase 4 shared contract: playback types used by the core and the app.
// Fixed after task 0; do not change a public signature or shared type.

/// Where the listener is in a book, as text rather than time, so it survives a re-render with another voice.
public struct PlaybackPosition: Codable, Sendable, Hashable {
    public var chapterID: UUID
    /// Chapter-wide sentence index (the same index as `SentenceTiming.index`).
    public var sentenceIndex: Int
    /// Seconds after that sentence's start in the chapter file, at speed 1.0. Never negative.
    public var secondsIntoSentence: Double
    public var savedAt: Date

    public init(chapterID: UUID, sentenceIndex: Int = 0, secondsIntoSentence: Double = 0, savedAt: Date = Date()) {
        self.chapterID = chapterID; self.sentenceIndex = sentenceIndex
        self.secondsIntoSentence = secondsIntoSentence; self.savedAt = savedAt
    }
}

/// Everything the player remembers about one book, saved as `Books/<id>/position.json`.
public struct BookPlaybackState: Codable, Sendable, Hashable {
    public var bookID: UUID
    /// Nil before the book was ever played.
    public var position: PlaybackPosition?
    /// Playback speed for this book, within `PlaybackSpeed.range`.
    public var speed: Double
    /// Chapters listened to the end.
    public var finishedChapterIDs: Set<UUID>
    /// True once the last chapter was listened to the end.
    public var isFinished: Bool

    public init(bookID: UUID, position: PlaybackPosition? = nil, speed: Double = PlaybackSpeed.default,
                finishedChapterIDs: Set<UUID> = [], isFinished: Bool = false) {
        self.bookID = bookID; self.position = position; self.speed = speed
        self.finishedChapterIDs = finishedChapterIDs; self.isFinished = isFinished
    }
}

/// Speeds the player offers. Chapters are always rendered at normal speed; speed is applied in playback.
public enum PlaybackSpeed {
    public static let range: ClosedRange<Double> = 1.0...2.5
    public static let `default`: Double = 1.0
    /// Choices shown in the speed menus, ascending.
    public static let steps: [Double] = [1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5]

    /// Clamps any value into `range`.
    public static func clamp(_ speed: Double) -> Double {
        min(max(speed, range.lowerBound), range.upperBound)
    }

    /// Short label such as "1×", "1.25×".
    public static func label(_ speed: Double) -> String {
        let text = speed.formatted(.number.precision(.fractionLength(0...2)))
        return "\(text)×"
    }
}

/// When the sleep timer stops playback.
public enum SleepTimerSetting: Codable, Sendable, Hashable {
    case off
    /// Stop when the current chapter ends.
    case endOfChapter
    /// Stop after this many minutes of wall-clock time.
    case minutes(Int)

    /// Minute choices offered in the menus.
    public static let offeredMinutes: [Int] = [15, 30, 60]
}
