import Foundation
import Observation
import Synchronization
import AudiobookCore

/// Holds the output folder for the render queue, whose closure runs off the main actor.
private final class OutputFolderBox: Sendable {
    private let url = Mutex<URL?>(nil)

    var value: URL? {
        get { url.withLock { $0 } }
        set { url.withLock { $0 = newValue } }
    }
}

/// Progress of one book's rendering, for the sidebar and the Chapters tab.
struct RenderProgress {
    var total: Int
    var done: Int
    /// 1-based position of the chapter being worked on.
    var current: Int
    /// 0...1 over all chapters of the plan.
    var fraction: Double
}

/// App-side owner of the render queue: statuses per chapter, voice settings, and creating plans.
@MainActor
@Observable
final class RenderModel {
    private enum Keys {
        static let voice = "speechVoiceIdentifier"
        /// Set once the saved voice has been moved to the default Kokoro voice (when Kokoro voices arrived).
        static let kokoroDefaultApplied = "kokoroDefaultApplied"
        static let rate = "speechRate"
        static let tuning = "audioTuning"
    }
    static let rateRange: ClosedRange<Float> = 0.4...0.6

    /// Chapter statuses by book, then by stable chapter id.
    private(set) var statuses: [UUID: [UUID: ChapterRenderStatus]] = [:]

    /// Saved voice identifier: a Kokoro voice (`kokoro.…`) or an Apple voice.
    var voiceIdentifier: String? {
        didSet { UserDefaults.standard.set(voiceIdentifier, forKey: Keys.voice) }
    }
    var speechRate: Float {
        didSet { UserDefaults.standard.set(speechRate, forKey: Keys.rate) }
    }
    /// Advanced audio settings for new audiobooks.
    var tuning: AudioTuning {
        didSet {
            // A sample rate the bit rate does not fit (e.g. 24 kHz with 96 kbps) moves the bit rate down.
            let fixed = tuning.withSupportedBitRate
            if fixed != tuning { tuning = fixed }  // no recursion: setting inside didSet does not call it again
            UserDefaults.standard.set(try? JSONEncoder().encode(tuning), forKey: Keys.tuning)
        }
    }

    /// The settings a new audiobook gets right now.
    var currentSettings: RenderSettings {
        tuning.settings(voiceIdentifier: voiceIdentifier, speechRate: speechRate)
    }

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let outputBox = OutputFolderBox()
    @ObservationIgnored private let queue: RenderQueue
    @ObservationIgnored private var started = false
    @ObservationIgnored private var removedBooks: Set<UUID> = []
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    init(store: LibraryStore = LibraryStore()) {
        self.store = store
        let defaults = UserDefaults.standard
        // Kokoro Heart becomes the voice once, replacing an earlier Apple choice; later choices are kept.
        if defaults.bool(forKey: Keys.kokoroDefaultApplied) {
            voiceIdentifier = defaults.string(forKey: Keys.voice) ?? KokoroVoices.defaultIdentifier
        } else {
            voiceIdentifier = KokoroVoices.defaultIdentifier
            defaults.set(KokoroVoices.defaultIdentifier, forKey: Keys.voice)
            defaults.set(true, forKey: Keys.kokoroDefaultApplied)
        }
        let saved = defaults.object(forKey: Keys.rate) as? Float
        speechRate = min(max(saved ?? 0.5, Self.rateRange.lowerBound), Self.rateRange.upperBound)
        tuning = (defaults.data(forKey: Keys.tuning).flatMap { try? JSONDecoder().decode(AudioTuning.self, from: $0) }
            ?? .recommended).withSupportedBitRate
        let box = outputBox
        queue = RenderQueue(booksDirectory: store.booksDirectory,
                            outputDirectory: { box.value },
                            loadDocument: { id in try store.loadDocument(for: id) },
                            synthesizer: VoiceRouter(), assembler: AudioEncoder())
    }

    /// Tells the queue where finished chapters go. Call whenever `OutputFolderStore.folderURL` changes.
    func setOutputFolder(_ url: URL?) { outputBox.value = url }

    /// Once at launch: starts listening, loads every book's saved statuses and resumes unfinished plans.
    func start(bookIDs: [UUID]) async {
        guard !started else { return }
        started = true
        let stream = await queue.events()
        eventTask = Task { [weak self] in
            for await event in stream {
                self?.apply(event)
            }
        }
        for id in bookIDs { await refresh(id) }
        await queue.resumeSavedPlans()
        for id in bookIDs { await refresh(id) }
    }

    private func apply(_ event: RenderEvent) {
        guard !removedBooks.contains(event.bookID) else { return }
        statuses[event.bookID, default: [:]][event.chapterID] = event.status
    }

    private func refresh(_ bookID: UUID) async {
        let loaded = await queue.statuses(bookID: bookID)
        guard !removedBooks.contains(bookID) else { return }
        if loaded.isEmpty { statuses[bookID] = nil } else { statuses[bookID] = loaded }
    }

    // MARK: - Queries

    func status(of chapterID: UUID, in bookID: UUID) -> ChapterRenderStatus? { statuses[bookID]?[chapterID] }

    /// The book's saved render plan (included chapters in reading order), read from disk; nil when the book was
    /// never queued. Used by the player for its chapter list.
    func savedPlan(for bookID: UUID) -> BookRenderPlan? {
        RenderQueue.savedPlan(booksDirectory: store.booksDirectory, bookID: bookID)
    }

    /// Loads the book's statuses from the queue when none are known yet (for example when the player asks
    /// before `start` has reached the book). Changes nothing in the queue.
    func loadStatusesIfNeeded(for bookID: UUID) async {
        guard statuses[bookID] == nil, !removedBooks.contains(bookID) else { return }
        await refresh(bookID)
    }

    /// Progress of a book while any of its chapters is queued or rendering, else nil.
    func progress(for bookID: UUID) -> RenderProgress? {
        guard let all = statuses[bookID], !all.isEmpty else { return nil }
        var done = 0, active = 0
        var partial = 0.0
        for status in all.values {
            switch status {
            case .ready: done += 1
            case .queued: active += 1
            case .rendering(let p): active += 1; partial += p
            case .failed: break
            }
        }
        guard active > 0 else { return nil }
        let total = all.count
        return RenderProgress(total: total, done: done, current: min(done + 1, total),
                              fraction: (Double(done) + partial) / Double(total))
    }

    /// The book to show in the sidebar card: one that is rendering, else one with queued chapters.
    var activeBookID: UUID? {
        let active = statuses.keys.filter { progress(for: $0) != nil }
        return active.first { statuses[$0]?.values.contains(where: \.isRendering) == true } ?? active.first
    }

    // MARK: - Actions

    /// Queues the included chapters of the book with the current voice and rate.
    func createAudiobook(book: LibraryBook, result: DetectionResult, isIncluded: (Int) -> Bool) async {
        let indexes = result.chapters.indices.filter(isIncluded)
        await enqueue(book: book, result: result, indexes: Set(indexes))
    }

    /// Moves a chapter to the front of the queue, queueing it first when needed.
    func renderNext(book: LibraryBook, result: DetectionResult, index: Int, isIncluded: (Int) -> Bool) async {
        let chapterID = result.chapters[index].stableID(bookID: book.id)
        switch status(of: chapterID, in: book.id) {
        case .ready, .rendering: return
        case .queued: break
        case .failed, nil:
            var indexes = Set(result.chapters.indices.filter(isIncluded))
            indexes.insert(index)
            await enqueue(book: book, result: result, indexes: indexes)
        }
        await queue.prioritize(bookID: book.id, chapterID: chapterID)
    }

    /// Stops rendering the book. Finished chapters stay.
    func stop(bookID: UUID) async {
        await queue.cancel(bookID: bookID)
        await refresh(bookID)
        // The queue forgets queued chapters; drop any stale queued or rendering entries here too.
        statuses[bookID] = statuses[bookID]?.filter { !$0.value.isActive }
    }

    /// Cancels the book's render when it is removed from the library, and waits until it has stopped.
    func bookRemoved(_ bookID: UUID) async {
        removedBooks.insert(bookID)
        statuses[bookID] = nil
        await queue.cancelAndWait(bookID: bookID)
    }

    private func enqueue(book: LibraryBook, result: DetectionResult, indexes: Set<Int>) async {
        let chapters = indexes.sorted().enumerated().map { position, index in
            let detected = result.chapters[index]
            var chapter = Chapter(order: position, detected: detected, id: detected.stableID(bookID: book.id))
            chapter.isIncluded = true
            return chapter
        }
        guard !chapters.isEmpty else { return }
        let settings = currentSettings
        let plan = BookRenderPlan(bookID: book.id, bookTitle: book.metadata.title, author: book.metadata.author,
                                  chapters: chapters, settings: settings)
        let cover = try? Data(contentsOf: store.coverURL(for: book.id))
        removedBooks.remove(book.id)
        await queue.enqueue(plan, coverImage: cover)
        await refresh(book.id)
    }
}
