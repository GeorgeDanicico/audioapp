import Foundation

// Shared types for Phase 3 (rendering). See docs/PHASE-3-PLAN.md.
//
// Pipeline per chapter:
//   CleanedChapter ─► ParagraphSynthesizing (one CAF per paragraph, cached) ─► ChapterAssembling (one .m4a)
//   └─ RenderQueue orders the work, saves progress, and resumes after a quit from the last finished paragraph.

/// Speech and encoding settings for one render. Saved with the plan, so a resumed render sounds the same.
public struct RenderSettings: Codable, Sendable, Hashable {
    /// Voice to use; nil means `VoiceCatalog.bestDefault()`. Resolved defensively (identifiers can change).
    public var voiceIdentifier: String?
    /// `AVSpeechUtterance.rate`, 0...1. 0.5 is the system default rate.
    public var speechRate: Float
    /// Silence after a heading paragraph (the spoken chapter title or an `isHeading` paragraph), in seconds.
    public var headingPause: Double
    /// Silence between ordinary paragraphs, in seconds.
    public var paragraphPause: Double
    /// Sample rate of cached paragraph audio and of the chapter file.
    public var sampleRate: Double
    /// AAC target bit rate of the chapter file (mono).
    public var bitRate: Int

    public init(voiceIdentifier: String? = nil, speechRate: Float = 0.5, headingPause: Double = 0.8,
                paragraphPause: Double = 0.4, sampleRate: Double = 22050, bitRate: Int = 64000) {
        self.voiceIdentifier = voiceIdentifier; self.speechRate = speechRate
        self.headingPause = headingPause; self.paragraphPause = paragraphPause
        self.sampleRate = sampleRate; self.bitRate = bitRate
    }
}

/// When a sentence starts, in seconds. Relative to its paragraph in `ParagraphAudio`,
/// relative to the chapter file in `ChapterTimings`.
public struct SentenceTiming: Codable, Sendable, Hashable {
    /// Chapter-wide `Sentence.index`.
    public var index: Int
    public var startSeconds: Double

    public init(index: Int, startSeconds: Double) {
        self.index = index; self.startSeconds = startSeconds
    }
}

// MARK: - Speech

/// One paragraph rendered to a cached audio file.
public struct ParagraphAudio: Codable, Sendable, Hashable {
    /// Length of the audio in the file, in seconds.
    public var duration: Double
    /// Start of each of the paragraph's sentences, relative to the start of the file.
    /// One entry per `CleanedParagraph.sentences` element, same order, monotonic.
    public var sentenceOffsets: [SentenceTiming]
    /// The voice actually used (after resolving `RenderSettings.voiceIdentifier`).
    public var voiceIdentifier: String

    public init(duration: Double, sentenceOffsets: [SentenceTiming], voiceIdentifier: String) {
        self.duration = duration; self.sentenceOffsets = sentenceOffsets; self.voiceIdentifier = voiceIdentifier
    }
}

/// Speaks text into audio files. Implemented by `SpeechRenderer`; tests use fakes.
public protocol ParagraphSynthesizing: Sendable {
    /// Speaks one paragraph and writes it to `fileURL` as a CAF file: linear PCM, 16-bit integer, mono,
    /// `settings.sampleRate`. Overwrites an existing file. Throws `RenderError` on failure; on cancellation
    /// of the calling task it stops speaking and throws `CancellationError`.
    func render(_ paragraph: CleanedParagraph, settings: RenderSettings, to fileURL: URL) async throws -> ParagraphAudio
}

// MARK: - Encoding

/// Tags written into a chapter file.
public struct ChapterAudioMetadata: Sendable, Hashable {
    /// Chapter title (song name).
    public var title: String
    /// Book title (album).
    public var bookTitle: String
    /// Book author (artist and album artist).
    public var author: String?
    /// 1-based position among the rendered chapters, and how many there are.
    public var trackNumber: Int
    public var trackCount: Int
    /// Cover art, PNG or JPEG.
    public var coverImage: Data?

    public init(title: String, bookTitle: String, author: String?, trackNumber: Int, trackCount: Int,
                coverImage: Data? = nil) {
        self.title = title; self.bookTitle = bookTitle; self.author = author
        self.trackNumber = trackNumber; self.trackCount = trackCount; self.coverImage = coverImage
    }
}

/// One cached paragraph file to put into a chapter, with the silence that comes before it.
public struct AssemblyPart: Sendable, Hashable {
    public var fileURL: URL
    public var silenceBefore: Double

    public init(fileURL: URL, silenceBefore: Double) {
        self.fileURL = fileURL; self.silenceBefore = silenceBefore
    }
}

/// What assembling a chapter produced.
public struct AssembledChapter: Sendable, Hashable {
    /// Length of the chapter file, in seconds.
    public var duration: Double
    /// Where each part's audio starts in the chapter file (after its silence), same order as the parts.
    public var partStartSeconds: [Double]

    public init(duration: Double, partStartSeconds: [Double]) {
        self.duration = duration; self.partStartSeconds = partStartSeconds
    }
}

/// Joins cached paragraph files into one AAC `.m4a`. Implemented by `AudioEncoder`.
public protocol ChapterAssembling: Sendable {
    /// Writes the parts in order, each preceded by its silence, as AAC (mono, `settings.sampleRate`,
    /// `settings.bitRate`) with the metadata and cover. Writes to a temporary file next to `destination` and
    /// moves it into place only when complete, replacing any existing file.
    func assemble(parts: [AssemblyPart], metadata: ChapterAudioMetadata, settings: RenderSettings,
                  to destination: URL) async throws -> AssembledChapter
}

// MARK: - Queue

/// What the app asks to render for one book: the included chapters in reading order.
public struct BookRenderPlan: Codable, Sendable, Hashable {
    public var bookID: UUID
    public var bookTitle: String
    public var author: String?
    /// Included chapters only, in reading order. `Chapter.id` must be stable for the same chapter across launches.
    public var chapters: [Chapter]
    public var settings: RenderSettings

    public init(bookID: UUID, bookTitle: String, author: String?, chapters: [Chapter], settings: RenderSettings) {
        self.bookID = bookID; self.bookTitle = bookTitle; self.author = author
        self.chapters = chapters; self.settings = settings
    }
}

/// State of one chapter in the queue, as the UI shows it.
public enum ChapterRenderStatus: Codable, Sendable, Hashable {
    case queued
    /// `progress` is 0...1 (paragraphs done / paragraphs, then assembly).
    case rendering(progress: Double)
    /// `fileURL` is the finished `.m4a` in the output folder.
    case ready(fileURL: URL, duration: Double)
    case failed(message: String)

    public var isFinished: Bool {
        if case .ready = self { return true }
        return false
    }

    public var isRendering: Bool {
        if case .rendering = self { return true }
        return false
    }

    /// Queued or rendering: still waiting for its file.
    public var isActive: Bool {
        switch self {
        case .queued, .rendering: true
        case .ready, .failed: false
        }
    }
}

/// Sent whenever a chapter's status changes.
public struct RenderEvent: Sendable, Hashable {
    public var bookID: UUID
    public var chapterID: UUID
    public var status: ChapterRenderStatus

    public init(bookID: UUID, chapterID: UUID, status: ChapterRenderStatus) {
        self.bookID = bookID; self.chapterID = chapterID; self.status = status
    }
}

/// Sentence start times for a finished chapter file, saved as `Books/<id>/timings/<chapterID>.json`.
public struct ChapterTimings: Codable, Sendable, Hashable {
    public var chapterID: UUID
    public var voiceIdentifier: String
    public var duration: Double
    /// Chapter-wide sentence indexes with start times in the chapter file, monotonic.
    public var sentences: [SentenceTiming]

    public init(chapterID: UUID, voiceIdentifier: String, duration: Double, sentences: [SentenceTiming]) {
        self.chapterID = chapterID; self.voiceIdentifier = voiceIdentifier
        self.duration = duration; self.sentences = sentences
    }
}

public enum RenderError: Error, LocalizedError, Sendable, Hashable {
    /// No usable English voice is installed.
    case noVoice
    /// The synthesizer did not finish a paragraph in time.
    case speechTimedOut(seconds: Double)
    /// The synthesizer cancelled or produced no audio.
    case speechFailed(String)
    case encodingFailed(String)
    /// The output folder is not set or cannot be written.
    case outputFolderUnavailable(String)
    /// The chapter has no text to speak after cleanup.
    case emptyChapter

    public var errorDescription: String? {
        switch self {
        case .noVoice: "No English voice is installed. Add one in System Settings → Accessibility → Spoken Content."
        case .speechTimedOut(let s): "Speech stopped responding after \(Int(s)) seconds."
        case .speechFailed(let m): "Speech failed: \(m)"
        case .encodingFailed(let m): "Could not write the audio file: \(m)"
        case .outputFolderUnavailable(let m): "The audiobook folder cannot be used: \(m)"
        case .emptyChapter: "This chapter has no text to read after cleanup."
        }
    }
}
