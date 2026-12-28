import Foundation

// Working data of the render queue, per book:
//
//   Books/<id>/render/plan.json                 SavedRenderPlan (plan, cancelled flag, when it was saved)
//   Books/<id>/render/cover                     cover image bytes (PNG or JPEG), absent when the book has none
//   Books/<id>/render/state/<chapterID>.json    ChapterRenderState (key, finished paragraphs, ready file)
//   Books/<id>/render/cache/<chapterID>/p0000.caf  cached paragraph audio, removed once the chapter file is written
//   Books/<id>/timings/<chapterID>.json         ChapterTimings of the finished chapter file
//
// Every file is written atomically (temporary file, then rename), so a crash leaves either the old or the new file.

/// What a chapter's cached audio depends on. A different key means the cache is thrown away.
struct ChapterRenderKey: Codable, Sendable, Hashable {
    var settings: RenderSettings
    var range: ChapterRange
    var title: String
    var trackNumber: Int
    var trackCount: Int
    var cleanerVersion: Int
    /// The voice `settings.voiceIdentifier` resolved to when the key was made ("" when none was found).
    var voice: String
    /// `SpeechTextShaper.version` when `settings.shapeText` is on, else 0 (also in keys saved before it existed).
    var shaperVersion: Int = 0
    /// `KokoroEngine.version` for a Kokoro voice, else 0 (also in keys saved before it existed).
    var engineVersion: Int = 0

    init(settings: RenderSettings, range: ChapterRange, title: String, trackNumber: Int, trackCount: Int,
         cleanerVersion: Int, voice: String, shaperVersion: Int = 0, engineVersion: Int = 0) {
        self.settings = settings; self.range = range; self.title = title
        self.trackNumber = trackNumber; self.trackCount = trackCount
        self.cleanerVersion = cleanerVersion; self.voice = voice; self.shaperVersion = shaperVersion
        self.engineVersion = engineVersion
    }

    private enum CodingKeys: String, CodingKey {
        case settings, range, title, trackNumber, trackCount, cleanerVersion, voice, shaperVersion, engineVersion
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = try c.decode(RenderSettings.self, forKey: .settings)
        range = try c.decode(ChapterRange.self, forKey: .range)
        title = try c.decode(String.self, forKey: .title)
        trackNumber = try c.decode(Int.self, forKey: .trackNumber)
        trackCount = try c.decode(Int.self, forKey: .trackCount)
        cleanerVersion = try c.decode(Int.self, forKey: .cleanerVersion)
        voice = try c.decode(String.self, forKey: .voice)
        shaperVersion = try c.decodeIfPresent(Int.self, forKey: .shaperVersion) ?? 0
        engineVersion = try c.decodeIfPresent(Int.self, forKey: .engineVersion) ?? 0
    }
}

/// A finished chapter file.
struct ReadyChapter: Codable, Sendable, Hashable {
    var fileURL: URL
    var duration: Double
}

/// Saved progress of one chapter.
struct ChapterRenderState: Codable, Sendable, Hashable {
    var key: ChapterRenderKey
    /// Finished paragraphs by index in the speak list (title paragraph first).
    var paragraphs: [Int: ParagraphAudio] = [:]
    /// Set once the chapter file is written.
    var ready: ReadyChapter?
}

/// A plan as saved on disk.
struct SavedRenderPlan: Codable, Sendable {
    var plan: BookRenderPlan
    /// Set by `cancel(bookID:)`, so `resumeSavedPlans()` leaves the book alone.
    var cancelled: Bool
    var savedAt: Date
}

/// Paths and atomic reads/writes of the queue's working data. Plain values; safe to use from the actor.
struct RenderStore: Sendable {
    let booksDirectory: URL

    func bookDirectory(_ bookID: UUID) -> URL {
        booksDirectory.bookFolder(bookID)
    }

    func renderDirectory(_ bookID: UUID) -> URL {
        bookDirectory(bookID).appendingPathComponent("render", isDirectory: true)
    }

    func planURL(_ bookID: UUID) -> URL { renderDirectory(bookID).appendingPathComponent("plan.json") }
    func coverURL(_ bookID: UUID) -> URL { renderDirectory(bookID).appendingPathComponent("cover") }

    func stateURL(_ bookID: UUID, chapterID: UUID) -> URL {
        renderDirectory(bookID).appendingPathComponent("state", isDirectory: true)
            .appendingPathComponent("\(chapterID.uuidString).json")
    }

    /// `render/cache/`: paragraph audio of every chapter not yet written to its file.
    func cacheRoot(_ bookID: UUID) -> URL {
        renderDirectory(bookID).appendingPathComponent("cache", isDirectory: true)
    }

    func cacheDirectory(_ bookID: UUID, chapterID: UUID) -> URL {
        cacheRoot(bookID).appendingPathComponent(chapterID.uuidString, isDirectory: true)
    }

    func paragraphURL(_ bookID: UUID, chapterID: UUID, index: Int) -> URL {
        cacheDirectory(bookID, chapterID: chapterID).appendingPathComponent(String(format: "p%04d.caf", index))
    }

    func timingsURL(_ bookID: UUID, chapterID: UUID) -> URL {
        bookDirectory(bookID).appendingPathComponent("timings", isDirectory: true)
            .appendingPathComponent("\(chapterID.uuidString).json")
    }

    // MARK: Plans

    func savePlan(_ saved: SavedRenderPlan) throws {
        try JSONFile.write(saved, to: planURL(saved.plan.bookID))
    }

    func loadPlan(_ bookID: UUID) -> SavedRenderPlan? {
        JSONFile.readIfPresent(SavedRenderPlan.self, from: planURL(bookID))
    }

    /// Every readable saved plan under `booksDirectory`, oldest first.
    func allPlans() -> [SavedRenderPlan] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: booksDirectory, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { loadPlan($0) }
            .sorted { $0.savedAt < $1.savedAt }
    }

    func saveCover(_ data: Data?, bookID: UUID) throws {
        let url = coverURL(bookID)
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func loadCover(_ bookID: UUID) -> Data? {
        try? Data(contentsOf: coverURL(bookID))
    }

    // MARK: Chapter state

    func loadState(_ bookID: UUID, chapterID: UUID) -> ChapterRenderState? {
        JSONFile.readIfPresent(ChapterRenderState.self, from: stateURL(bookID, chapterID: chapterID))
    }

    /// Finished chapter files of the book that are still on disk, also of chapters no longer in its plan.
    func readyFiles(_ bookID: UUID) -> [URL] {
        let folder = renderDirectory(bookID).appendingPathComponent("state", isDirectory: true)
        let states = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return states.compactMap { JSONFile.readIfPresent(ChapterRenderState.self, from: $0)?.ready?.fileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func saveState(_ state: ChapterRenderState, bookID: UUID, chapterID: UUID) throws {
        try JSONFile.write(state, to: stateURL(bookID, chapterID: chapterID))
    }

    func saveTimings(_ timings: ChapterTimings, bookID: UUID) throws {
        try JSONFile.write(timings, to: timingsURL(bookID, chapterID: timings.chapterID))
    }

    func removeCache(_ bookID: UUID, chapterID: UUID) {
        try? FileManager.default.removeItem(at: cacheDirectory(bookID, chapterID: chapterID))
    }
}

/// File and folder names for finished chapters.
enum RenderFileNames {
    /// Longest name part kept, in characters.
    static let maxLength = 100

    /// A name that is safe as one path component: `/` and `:` become "-", control characters become spaces,
    /// runs of whitespace collapse, leading dots go, the ends are trimmed and the length capped.
    static func sanitize(_ name: String, fallback: String = "Untitled") -> String {
        var scalars = String.UnicodeScalarView()
        for s in name.unicodeScalars {
            if s == "/" || s == ":" {
                scalars.append("-")
            } else if CharacterSet.controlCharacters.contains(s) || CharacterSet.newlines.contains(s) {
                scalars.append(" ")
            } else {
                scalars.append(s)
            }
        }
        var text = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while text.hasPrefix(".") || text.hasPrefix(" ") { text.removeFirst() }
        if text.count > maxLength { text = String(text.prefix(maxLength)) }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? fallback : text
    }

    /// `NN - <Chapter title>.m4a`, NN at least two digits.
    static func chapterFileName(trackNumber: Int, title: String) -> String {
        String(format: "%02d", trackNumber) + " - " + sanitize(title) + ".m4a"
    }

    /// `<output>/<Book title>/NN - <Chapter title>.m4a`
    static func chapterFileURL(output: URL, bookTitle: String, trackNumber: Int, chapterTitle: String) -> URL {
        output.appendingPathComponent(sanitize(bookTitle), isDirectory: true)
            .appendingPathComponent(chapterFileName(trackNumber: trackNumber, title: chapterTitle))
    }
}
