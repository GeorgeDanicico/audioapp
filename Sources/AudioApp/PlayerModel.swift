import AppKit
import Foundation
import Observation
import OSLog
import AudiobookCore

private let log = Logger(category: "player")

/// One row of the player's chapter list: an included chapter of the current book's render plan, in order.
struct PlayerChapter: Identifiable, Hashable {
    /// Stable chapter id (`DetectedChapter.stableID`).
    var id: UUID
    var title: String
    /// 1-based position among the included chapters.
    var number: Int
    /// Render state; nil when the chapter is not queued.
    var status: ChapterRenderStatus?
    /// Known once the chapter is rendered.
    var duration: Double?
    var isFinished: Bool
}

/// App-side player: what is playing, the controls, position saving, waiting for renders and the sleep timer.
/// One instance for the app, shared by the player window, the menu bar popover and `NowPlayingController`.
@MainActor
@Observable
final class PlayerModel {
    // MARK: - State (read by views)

    /// The loaded book; nil when nothing is loaded.
    private(set) var currentBookID: UUID?
    private(set) var currentChapterID: UUID?
    private(set) var bookTitle: String = ""
    private(set) var author: String = ""
    private(set) var chapterTitle: String = ""
    private(set) var cover: NSImage?
    /// Included chapters of the loaded book, in order.
    private(set) var chapters: [PlayerChapter] = []

    private(set) var isPlaying = false
    /// True while the chosen chapter is being rendered; it starts by itself when ready.
    private(set) var isWaitingForRender = false
    /// Render progress (0...1) of the chapter being waited for; nil when not waiting.
    private(set) var waitingProgress: Double?
    /// Seconds into the current chapter, and its length (0 when unknown).
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    /// Playback speed of the loaded book.
    private(set) var speed: Double = PlaybackSpeed.default
    private(set) var sleep: SleepTimerSetting = .off
    /// Seconds left on a `.minutes` sleep timer; nil otherwise.
    private(set) var sleepRemaining: TimeInterval?
    /// Last problem to show (a failed chapter, a missing file); cleared by the next successful play.
    private(set) var errorMessage: String?

    /// The book played last (also after a relaunch), for "Resume" when nothing is loaded.
    private(set) var lastBookID: UUID?
    private(set) var lastBookTitle: String?

    /// True when a book is loaded.
    var hasBook: Bool { currentBookID != nil }
    /// 1-based number of the current chapter among `chapters`, if any.
    var currentChapterNumber: Int? { chapters.first { $0.id == currentChapterID }?.number }

    /// What to highlight in the current chapter's text right now; nil while its file is not loaded. Not observable:
    /// the reader asks for it again and again while playing.
    func readAlongHighlight() -> ReadAlongHighlight? {
        guard loadedChapterID != nil, loadingChapterID == nil, let engine, let loadedTimings else { return nil }
        return PositionMapper.highlight(at: engine.liveTime, timings: loadedTimings)
    }

    // MARK: - Private state

    /// A chapter chosen to play that is not rendered yet; it is loaded once its status turns `.ready`.
    private struct PendingChapter {
        var chapterID: UUID
        /// Where to start in it; nil = its start.
        var position: PlaybackPosition?
        /// Set once `renderNext` has returned, so a missing status afterwards means the render was stopped.
        var renderRequested = false
    }

    /// What to do once a book's chapter detection finishes (detection runs once per launch and book).
    private enum DetectionNeed {
        /// Start the book at its first included chapter (a book without a render plan).
        case resume
        /// Ask `RenderModel.renderNext` for this chapter.
        case render(UUID)
    }

    private struct DetectionWait {
        var bookID: UUID
        var need: DetectionNeed
        var token: Int
    }

    static let skipBackSeconds: Double = 15
    static let skipForwardSeconds: Double = 30

    private static let lastBookKey = "playerLastBookID"
    /// The sleep timer fades the volume out over this many seconds before it stops playback.
    private static let fadeSeconds: Double = 5
    /// Seconds between position saves while playing.
    private static let saveInterval: TimeInterval = 5
    /// `previousChapter` goes to the start of the current chapter when further in than this.
    private static let restartThreshold: Double = 3

    @ObservationIgnored private var render: RenderModel?
    @ObservationIgnored private var library: LibraryModel?
    @ObservationIgnored private var engine: PlaybackEngine?
    @ObservationIgnored private var positionStore: PositionStore?
    @ObservationIgnored private var booksDirectory: URL?
    @ObservationIgnored private var terminateObserver: (any NSObjectProtocol)?

    /// Saved state of the loaded book; every change is mirrored into `stateCache`.
    @ObservationIgnored private var bookState: BookPlaybackState? {
        didSet { if let bookState { stateCache[bookState.bookID] = bookState } }
    }
    /// States read or written this session, so switching books does not race a save still on its way to disk.
    @ObservationIgnored private var stateCache: [UUID: BookPlaybackState] = [:]
    /// The loaded book's saved render plan.
    @ObservationIgnored private var plan: BookRenderPlan?
    /// Chapter ids in `RenderModel.statuses` when `plan` was read; a change means the plan may have changed.
    @ObservationIgnored private var planStatusKeys: Set<UUID>?

    /// Bumped by every user choice (and chapter advance); async work started for an older token is dropped.
    @ObservationIgnored private var token = 0
    @ObservationIgnored private var pending: PendingChapter?
    @ObservationIgnored private var detectionWait: DetectionWait?
    /// The chapter whose file `engine.load` is loading, and whether to play once loaded.
    @ObservationIgnored private var loadingChapterID: UUID?
    @ObservationIgnored private var loadAutoplay = false
    /// The chapter whose file is loaded in the engine, the status it was loaded from and its timings.
    @ObservationIgnored private var loadedChapterID: UUID?
    @ObservationIgnored private var loadedStatus: ChapterRenderStatus?
    @ObservationIgnored private var loadedTimings: ChapterTimings?
    /// Set when the loaded chapter is queued or rendering again; it is reloaded when it is ready.
    @ObservationIgnored private var loadedNeedsReload = false
    /// True after the loaded file played to its end; the engine's `play()` does nothing until a seek back.
    @ObservationIgnored private var loadedAtEnd = false
    /// Position in `currentChapterID` while its file is not loaded (waiting, loading, stopped before it).
    @ObservationIgnored private var unloadedPosition: PlaybackPosition?

    @ObservationIgnored private var sleepTimer = SleepTimer()
    /// The sleep timer runs on a clock that stands still while not playing: real time minus paused time.
    @ObservationIgnored private var sleepClockOffset: TimeInterval = 0
    @ObservationIgnored private var sleepClockPausedAt: Date? = Date()

    @ObservationIgnored private var lastSave = Date.distantPast
    /// Saves run one after another in this chain, so an older state never overwrites a newer one.
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    // MARK: - Setup

    /// Connects the player to the other models. Called from `RootView.task`; calling it again does nothing.
    func attach(render: RenderModel, library: LibraryModel) {
        guard self.render == nil else { return }
        self.render = render
        self.library = library
        let booksDirectory = library.store.booksDirectory
        self.booksDirectory = booksDirectory
        positionStore = PositionStore(booksDirectory: booksDirectory)

        let engine = PlaybackEngine()
        engine.onTime = { [weak self] seconds in self?.engineTime(seconds) }
        engine.onEnded = { [weak self] in self?.engineEnded() }
        engine.onFailed = { [weak self] error in self?.engineFailed(error) }
        self.engine = engine

        let defaults = UserDefaults.standard
        if let text = defaults.string(forKey: Self.lastBookKey), let id = UUID(uuidString: text),
           let book = library.book(id) {
            lastBookID = id
            lastBookTitle = book.metadata.title
        } else {
            defaults.removeObject(forKey: Self.lastBookKey)
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationWillTerminate() }
        }
        observeModels()
    }

    /// Stops playback if the book is loaded and deletes its saved position. Called when a book is removed.
    func bookRemoved(_ bookID: UUID) async {
        if currentBookID == bookID {
            _ = nextToken()
            engine?.unload()
            clearBook()
        }
        stateCache[bookID] = nil
        if lastBookID == bookID {
            lastBookID = nil
            lastBookTitle = nil
            UserDefaults.standard.removeObject(forKey: Self.lastBookKey)
        }
        // Let a save still on its way finish first, so it cannot recreate the file after the removal.
        await saveTask?.value
        await positionStore?.remove(bookID: bookID)
    }

    // MARK: - Actions

    /// Plays the chapter from its saved position (or its start), rendering it first when needed.
    func play(bookID: UUID, chapterID: UUID) {
        guard render != nil else { return }
        if bookID == currentBookID, chapterID == currentChapterID, bookState?.bookID == bookID {
            resumeCurrent()
            return
        }
        let token = nextToken()
        Task { [weak self] in
            guard let self, await self.switchBook(to: bookID, token: token) else { return }
            let saved = self.bookState?.position
            self.startChapter(chapterID, position: saved?.chapterID == chapterID ? saved : nil,
                              autoplay: true, token: token)
        }
    }

    /// Plays the book from its saved position, or from its first included chapter.
    func resume(bookID: UUID) {
        guard render != nil else { return }
        if bookID == currentBookID, currentChapterID != nil, bookState?.bookID == bookID,
           bookState?.isFinished != true {
            resumeCurrent()
            return
        }
        let token = nextToken()
        Task { [weak self] in
            guard let self, await self.switchBook(to: bookID, token: token) else { return }
            self.startAtSavedPosition(token: token)
        }
    }

    /// Resumes `lastBookID` when nothing is loaded.
    func togglePlayPause() {
        guard let bookID = currentBookID else {
            if let lastBookID { resume(bookID: lastBookID) }
            return
        }
        if isPlaying || isWaitingForRender {
            pause()
        } else {
            resume(bookID: bookID)
        }
    }

    func pause() {
        if loadingChapterID != nil { loadAutoplay = false }
        if pending != nil || detectionWait != nil {
            pending = nil
            detectionWait = nil
            setWaiting(false)
        }
        if loadedChapterID != nil { engine?.pause() }
        if isPlaying { isPlaying = false }
        sleepClockStop()
        engine?.volume = 1
        savePosition()
    }

    /// Back 15 seconds.
    func skipBack() { skip(by: -Self.skipBackSeconds) }

    /// Forward 30 seconds.
    func skipForward() { skip(by: Self.skipForwardSeconds) }

    /// More than 3 s into the chapter: its start; else the previous chapter.
    func previousChapter() {
        guard let current = currentChapterID else { return }
        let isLoaded = loadedChapterID == current && loadingChapterID == nil
        if isLoaded, elapsed > Self.restartThreshold {
            scrub(to: 0)
            return
        }
        let ids = chapters.map(\.id)
        guard let index = ids.firstIndex(of: current), index > 0 else {
            if isLoaded { scrub(to: 0) }
            return
        }
        goToChapter(ids[index - 1])
    }

    func nextChapter() {
        guard let current = currentChapterID else { return }
        let ids = chapters.map(\.id)
        guard let index = ids.firstIndex(of: current), index + 1 < ids.count else { return }
        goToChapter(ids[index + 1])
    }

    /// Seeks to `seconds` in the current chapter, keeping the playing state unless `thenPlay`.
    func scrub(to seconds: Double, thenPlay: Bool = false) {
        guard let engine, loadedChapterID != nil, loadingChapterID == nil else { return }
        let token = self.token
        Task { [weak self] in
            await engine.seek(to: max(0, seconds))
            self?.seekFinished(token: token)
            if thenPlay { self?.playAfterSeek(token: token) }
        }
    }

    /// Plays from the word at `offset` (UTF-16) in a sentence of the current chapter, or from the start of the
    /// sentence when its words have no times.
    func play(fromSentence index: Int, offset: Int) {
        guard let loadedTimings,
              let seconds = PositionMapper.seconds(ofSentence: index, offset: offset, timings: loadedTimings) else { return }
        scrub(to: seconds, thenPlay: true)
    }

    /// Sets the speed (clamped to `PlaybackSpeed.range`), saved for this book.
    func setSpeed(_ speed: Double) {
        let clamped = PlaybackSpeed.clamp(speed)
        if self.speed != clamped { self.speed = clamped }
        engine?.rate = clamped
        guard var state = bookState, state.bookID == currentBookID else { return }
        state.speed = clamped
        bookState = state
        persist(state)
    }

    /// Sets the sleep timer. `.minutes` counts playing time only; the volume fades over its last 5 s.
    /// `.endOfChapter` stops when the current chapter ends. Either resets to `.off` once it fires.
    func setSleep(_ setting: SleepTimerSetting) {
        if case .off = setting {
            sleepTimer.cancel()
        } else {
            sleepTimer.start(setting, now: sleepNow())
        }
        if sleep != setting { sleep = setting }
        let remaining = sleepTimer.remaining(now: sleepNow()).map { $0.rounded(.up) }
        if sleepRemaining != remaining { sleepRemaining = remaining }
        engine?.volume = 1
    }

    // MARK: - Starting chapters

    /// Makes `bookID` the loaded book: saves the old book's position, shows the new book and reads its saved state
    /// (speed, finished chapters, position). Returns false when the book is gone or a newer choice was made.
    private func switchBook(to bookID: UUID, token: Int) async -> Bool {
        guard let library, let render, library.book(bookID) != nil else { return false }
        if currentBookID != bookID {
            savePosition()
            engine?.unload()
            clearBook()
            currentBookID = bookID
            cover = library.cover(for: bookID)
            plan = render.savedPlan(for: bookID)
            refreshBookInfo()
            setLastBook(bookID)
        }
        if bookState?.bookID != bookID {
            await render.loadStatusesIfNeeded(for: bookID)
            var state = stateCache[bookID]
            if state == nil, let positionStore {
                state = await positionStore.load(bookID: bookID)
            }
            guard currentBookID == bookID else { return false }
            if bookState?.bookID != bookID {
                let loaded = state ?? BookPlaybackState(bookID: bookID)
                bookState = loaded
                speed = PlaybackSpeed.clamp(loaded.speed)
                engine?.rate = speed
            }
            planStatusKeys = nil
            modelsChanged()
        }
        return token == self.token
    }

    /// Starts the loaded book where it was left: the saved position, else the first included chapter.
    /// A finished book starts over.
    private func startAtSavedPosition(token: Int) {
        guard var state = bookState else { return }
        if state.isFinished {
            state.isFinished = false
            state.finishedChapterIDs = []
            state.position = nil
            bookState = state
            rebuildChapters()
        }
        let ids = chapters.map(\.id)
        if let position = state.position, ids.contains(position.chapterID) {
            startChapter(position.chapterID, position: position, autoplay: true, token: token)
        } else if let first = ids.first {
            // No position yet, or its chapter left the plan (chapter ids change when chapters are edited).
            startChapter(first, position: nil, autoplay: true, token: token)
        } else {
            startFirstIncludedChapter(token: token)
        }
    }

    /// For a book without a render plan: starts the first included chapter of its detection (rendering it).
    private func startFirstIncludedChapter(token: Int) {
        guard let bookID = currentBookID, let library else { return }
        switch library.detections[bookID] {
        case .done(let result)?:
            guard let index = result.chapters.indices.first(where: {
                library.isIncluded(result.chapters[$0], at: $0, in: bookID)
            }) else {
                errorMessage = "This book has no chapters to play."
                return
            }
            let chapterID = result.chapters[index].stableID(bookID: bookID)
            startChapter(chapterID, position: nil, autoplay: true, token: token)
        case .failed(let message)?:
            errorMessage = message
        case .running?, nil:
            detectionWait = DetectionWait(bookID: bookID, need: .resume, token: token)
            setWaiting(true, progress: 0)
            library.ensureDetection(for: bookID)
        }
    }

    /// Moves to another chapter of the loaded book from its start, keeping the playing state.
    private func goToChapter(_ chapterID: UUID) {
        let autoplay = isPlaying || isWaitingForRender
        startChapter(chapterID, position: nil, autoplay: autoplay, token: nextToken())
    }

    /// Makes `chapterID` the current chapter of the loaded book. A ready chapter is loaded at `position` (and
    /// played when `autoplay`); a failed one shows its message; any other one is rendered first and starts by
    /// itself when ready (only when `autoplay`). Saves the new position.
    private func startChapter(_ chapterID: UUID, position: PlaybackPosition?, autoplay: Bool, token: Int) {
        guard let bookID = currentBookID, let render, let engine, token == self.token else { return }
        let target = position?.chapterID == chapterID ? position : nil
        pending = nil
        detectionWait = nil
        setWaiting(false)
        loadingChapterID = nil
        loadedChapterID = nil
        loadedStatus = nil
        loadedTimings = nil
        loadedNeedsReload = false
        loadedAtEnd = false
        unloadedPosition = target ?? PlaybackPosition(chapterID: chapterID)
        if currentChapterID != chapterID { currentChapterID = chapterID }
        let title = title(of: chapterID) ?? ""
        if chapterTitle != title { chapterTitle = title }
        if elapsed != 0 { elapsed = 0 }
        if var state = bookState, state.isFinished {
            state.isFinished = false
            bookState = state
        }

        let status = render.status(of: chapterID, in: bookID)
        switch status {
        case .ready(let fileURL, let readyDuration)?:
            if duration != readyDuration { duration = readyDuration }
            startLoad(chapterID: chapterID, fileURL: fileURL, readyDuration: readyDuration, position: target,
                      autoplay: autoplay, token: token)
        case .failed(let message)?:
            unloadEngine(engine)
            errorMessage = message
        case .queued?, .rendering?, nil:
            unloadEngine(engine)
            if autoplay {
                pending = PendingChapter(chapterID: chapterID, position: target)
                setWaiting(true, progress: Self.progress(of: status))
                requestRender(chapterID: chapterID, token: token)
            }
        }
        rebuildChapters()
        savePosition()
    }

    /// Unloads the engine for a chapter that cannot play yet, showing it stopped with no known length.
    private func unloadEngine(_ engine: PlaybackEngine) {
        engine.unload()
        stopPlayingState()
        if duration != 0 { duration = 0 }
    }

    /// Asks `RenderModel.renderNext` to render the chapter first; needs the book's chapter detection, and waits
    /// for it when it is still running.
    private func requestRender(chapterID: UUID, token: Int) {
        guard let bookID = currentBookID, let library, let render, let book = library.book(bookID) else { return }
        switch library.detections[bookID] {
        case .done(let result)?:
            guard let index = result.chapterIDs(bookID: bookID).firstIndex(of: chapterID) else {
                failWaiting("This chapter is no longer in the book's chapter list. Choose another chapter.")
                return
            }
            Task { [weak self] in
                await render.renderNext(book: book, result: result, index: index) {
                    library.isIncluded(result.chapters[$0], at: $0, in: bookID)
                }
                self?.renderRequested(chapterID: chapterID, token: token)
            }
        case .failed(let message)?:
            failWaiting(message)
        case .running?, nil:
            detectionWait = DetectionWait(bookID: bookID, need: .render(chapterID), token: token)
            library.ensureDetection(for: bookID)
        }
    }

    private func renderRequested(chapterID: UUID, token: Int) {
        guard token == self.token, var waiting = pending, waiting.chapterID == chapterID else { return }
        waiting.renderRequested = true
        pending = waiting
        planStatusKeys = nil  // the plan may have been saved again
        modelsChanged()
    }

    /// Ends a wait for a render with a message.
    private func failWaiting(_ message: String) {
        pending = nil
        detectionWait = nil
        setWaiting(false)
        stopPlayingState()
        errorMessage = message
    }

    /// Loads a ready chapter file at `position`, then plays it when `autoplay` (still) holds.
    private func startLoad(chapterID: UUID, fileURL: URL, readyDuration: Double, position: PlaybackPosition?,
                           autoplay: Bool, token: Int) {
        guard let engine, let bookID = currentBookID, let booksDirectory else { return }
        sleepClockStop()
        loadedChapterID = nil
        loadingChapterID = chapterID
        loadAutoplay = autoplay
        unloadedPosition = position ?? PlaybackPosition(chapterID: chapterID)
        // While loading, `isPlaying` shows the intent, so the play button does not flicker between chapters.
        if isPlaying != autoplay { isPlaying = autoplay }
        let timings = PositionMapper.loadTimings(booksDirectory: booksDirectory, bookID: bookID, chapterID: chapterID)
        let start = Self.seconds(for: position, chapterID: chapterID, timings: timings)
        let status = ChapterRenderStatus.ready(fileURL: fileURL, duration: readyDuration)
        Task { [weak self] in
            do {
                try await engine.load(fileURL: fileURL, startAt: start)
            } catch {
                self?.loadFailed(error, chapterID: chapterID, token: token)
                return
            }
            self?.loadFinished(chapterID: chapterID, status: status, timings: timings, token: token)
        }
    }

    private func loadFinished(chapterID: UUID, status: ChapterRenderStatus, timings: ChapterTimings?, token: Int) {
        guard token == self.token, loadingChapterID == chapterID, let engine else { return }
        loadingChapterID = nil
        loadedChapterID = chapterID
        loadedStatus = status
        loadedTimings = timings
        loadedNeedsReload = false
        loadedAtEnd = false
        if case .ready(_, let readyDuration) = status {
            let length = engine.duration > 0 ? engine.duration : readyDuration
            if duration != length { duration = length }
        }
        elapsed = engine.currentTime
        errorMessage = nil
        if loadAutoplay {
            engine.play()
            if !isPlaying { isPlaying = true }
            sleepClockRun()
        } else if isPlaying {
            isPlaying = false
        }
        savePosition()
        // The chapter may have been re-rendered while it was loading.
        checkReRender()
    }

    private func loadFailed(_ error: any Error, chapterID: UUID, token: Int) {
        // A newer load or unload superseded this one: nothing to report.
        if error is CancellationError { return }
        guard token == self.token, loadingChapterID == chapterID else { return }
        loadingChapterID = nil
        stopPlayingState()
        errorMessage = error.localizedDescription
        log.error("Loading a chapter failed: \(String(describing: error), privacy: .public)")
    }

    /// Seconds in the chapter file for a saved position: mapped through the timings, else the raw seconds
    /// saved for a chapter without timings; 0 for no position or one in another chapter.
    private static func seconds(for position: PlaybackPosition?, chapterID: UUID, timings: ChapterTimings?) -> Double {
        guard let position, position.chapterID == chapterID else { return 0 }
        if let timings { return PositionMapper.seconds(for: position, timings: timings) }
        return max(0, position.secondsIntoSentence)
    }

    private static func progress(of status: ChapterRenderStatus?) -> Double {
        if case .rendering(let progress)? = status { return progress }
        return 0
    }

    // MARK: - Engine callbacks

    private func engineTime(_ seconds: Double) {
        guard loadedChapterID != nil, loadingChapterID == nil else { return }
        elapsed = seconds
        if let length = engine?.duration, length > 0, length != duration { duration = length }
        guard isPlaying else { return }
        tickSleepTimer()
        if isPlaying, Date().timeIntervalSince(lastSave) >= Self.saveInterval { savePosition() }
    }

    /// The loaded chapter played to its end: stop for an end-of-chapter sleep timer, else go on to the next
    /// included chapter; after the last one the book is finished.
    private func engineEnded() {
        guard let finished = loadedChapterID, finished == currentChapterID, loadingChapterID == nil else { return }
        loadedAtEnd = true
        sleepClockStop()
        if var state = bookState {
            state.finishedChapterIDs.insert(finished)
            bookState = state
        }
        rebuildChapters()
        let ids = chapters.map(\.id)
        guard let index = ids.firstIndex(of: finished) else {
            // The chapter left the plan meanwhile; stop rather than guess.
            stopPlayingState()
            savePosition()
            return
        }
        let next = index + 1 < ids.count ? ids[index + 1] : nil
        if sleepTimer.shouldStopAtChapterEnd {
            setSleep(.off)
            stopPlayingState()
            if let next {
                // Saves the position at the start of the next chapter; loads it paused when it is ready.
                startChapter(next, position: nil, autoplay: false, token: nextToken())
            } else {
                finishBook()
            }
        } else if let next {
            startChapter(next, position: nil, autoplay: true, token: nextToken())
        } else {
            finishBook()
        }
    }

    private func engineFailed(_ error: any Error) {
        guard loadedChapterID != nil, loadingChapterID == nil else { return }
        stopPlayingState()
        errorMessage = error.localizedDescription
        log.error("Playback failed: \(String(describing: error), privacy: .public)")
        savePosition()
    }

    /// After the last chapter: stopped, and saved as finished (the next resume starts the book over).
    private func finishBook() {
        stopPlayingState()
        guard var state = bookState else { return }
        state.isFinished = true
        bookState = state
        savePosition()
    }

    private func skip(by delta: Double) {
        guard let engine, loadedChapterID != nil, loadingChapterID == nil else { return }
        let token = self.token
        Task { [weak self] in
            await engine.skip(by: delta)
            self?.seekFinished(token: token)
        }
    }

    private func seekFinished(token: Int) {
        guard token == self.token, loadedChapterID != nil, loadingChapterID == nil, let engine else { return }
        elapsed = engine.currentTime
        if engine.duration <= 0 || engine.currentTime < engine.duration { loadedAtEnd = false }
        if !isPlaying { savePosition() }
    }

    /// Starts playback after a seek, also in a book that had been played to its end.
    private func playAfterSeek(token: Int) {
        // Still at the end: a newer seek replaced this one before it moved.
        guard token == self.token, loadedChapterID != nil, loadingChapterID == nil, !isPlaying, !loadedAtEnd else { return }
        if var state = bookState, state.isFinished {
            state.isFinished = false
            bookState = state
        }
        resumeCurrent()
    }

    // MARK: - Sleep timer

    /// Time on the sleep timer's clock, which only runs while playing.
    private func sleepNow() -> Date {
        (sleepClockPausedAt ?? Date()).addingTimeInterval(-sleepClockOffset)
    }

    private func sleepClockRun() {
        guard let pausedAt = sleepClockPausedAt else { return }
        sleepClockOffset += Date().timeIntervalSince(pausedAt)
        sleepClockPausedAt = nil
    }

    private func sleepClockStop() {
        if sleepClockPausedAt == nil { sleepClockPausedAt = Date() }
    }

    /// Called with every time update while playing: updates the time left, fades over the last 5 s, and pauses
    /// and saves when the timer runs out.
    private func tickSleepTimer() {
        guard case .minutes = sleep, let engine else { return }
        let now = sleepNow()
        if sleepTimer.shouldStop(now: now) {
            engine.pause()
            stopPlayingState()
            engine.volume = 1
            setSleep(.off)
            savePosition()
            return
        }
        let remaining = sleepTimer.remaining(now: now) ?? 0
        let shown = remaining.rounded(.up)
        if sleepRemaining != shown { sleepRemaining = shown }
        engine.volume = Float(min(1, max(0, remaining / Self.fadeSeconds)))
    }

    // MARK: - Observing the render and library models

    /// Re-arms itself after every change of the render statuses, detections or books.
    private func observeModels() {
        guard let render, let library else { return }
        withObservationTracking {
            _ = render.statuses
            _ = library.detections
            _ = library.books
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.modelsChanged()
                self?.observeModels()
            }
        }
    }

    /// Brings everything derived from the other models up to date and acts on what the player waits for.
    private func modelsChanged() {
        if let id = lastBookID, let title = library?.book(id)?.metadata.title, title != lastBookTitle {
            lastBookTitle = title
        }
        guard let bookID = currentBookID, let render else { return }
        let keys = Set((render.statuses[bookID] ?? [:]).keys)
        if keys != planStatusKeys {
            planStatusKeys = keys
            plan = render.savedPlan(for: bookID)
        }
        refreshBookInfo()
        rebuildChapters()
        checkDetectionWait()
        checkPending()
        checkReRender()
    }

    private func checkDetectionWait() {
        guard let wait = detectionWait, wait.bookID == currentBookID, let library else { return }
        guard wait.token == token else {
            detectionWait = nil
            return
        }
        switch library.detections[wait.bookID] {
        case .running?:
            return
        case .done?:
            detectionWait = nil
            switch wait.need {
            case .resume:
                setWaiting(false)
                startFirstIncludedChapter(token: wait.token)
            case .render(let chapterID):
                requestRender(chapterID: chapterID, token: wait.token)
            }
        case .failed(let message)?:
            failWaiting(message)
        case nil:
            failWaiting("The book's chapters could not be found.")
        }
    }

    /// The chapter being waited for: start it when ready, report a failure, or update the progress.
    private func checkPending() {
        guard let waiting = pending, let bookID = currentBookID, let render else { return }
        switch render.status(of: waiting.chapterID, in: bookID) {
        case .ready(let fileURL, let readyDuration)?:
            pending = nil
            setWaiting(false)
            if duration != readyDuration { duration = readyDuration }
            startLoad(chapterID: waiting.chapterID, fileURL: fileURL, readyDuration: readyDuration,
                      position: waiting.position, autoplay: true, token: token)
        case .failed(let message)?:
            failWaiting(message)
        case .rendering(let progress)?:
            setWaiting(true, progress: progress)
        case .queued?:
            setWaiting(true, progress: 0)
        case nil:
            if waiting.renderRequested { failWaiting("Rendering stopped before this chapter was ready.") }
        }
    }

    /// The loaded chapter was rendered again (new voice, or its file moved): reload it at the same sentence,
    /// mapped from the old timings to the new ones, keeping the playing state.
    private func checkReRender() {
        guard let chapterID = loadedChapterID, loadingChapterID == nil, let bookID = currentBookID,
              let render else { return }
        let status = render.status(of: chapterID, in: bookID)
        switch status {
        case .queued?, .rendering?:
            loadedNeedsReload = true
        case .ready(let fileURL, let readyDuration)?:
            guard loadedNeedsReload || status != loadedStatus else { return }
            let position = currentPosition()
            startLoad(chapterID: chapterID, fileURL: fileURL, readyDuration: readyDuration, position: position,
                      autoplay: isPlaying, token: nextToken())
        case .failed?, nil:
            break
        }
    }

    // MARK: - Derived state

    private func refreshBookInfo() {
        guard let bookID = currentBookID else { return }
        let book = library?.book(bookID)
        let title = book?.metadata.title ?? plan?.bookTitle ?? ""
        let author = book?.metadata.author ?? plan?.author ?? ""
        if bookTitle != title { bookTitle = title }
        if self.author != author { self.author = author }
        if let chapterID = currentChapterID, let chapter = self.title(of: chapterID), chapter != chapterTitle {
            chapterTitle = chapter
        }
    }

    /// `chapters` from the saved plan's included chapters, with their statuses and finished marks.
    private func rebuildChapters() {
        guard let bookID = currentBookID, let render else {
            if !chapters.isEmpty { chapters = [] }
            return
        }
        let finished = bookState?.finishedChapterIDs ?? []
        let included = (plan?.chapters ?? []).filter(\.isIncluded)
        let list = included.enumerated().map { offset, chapter in
            let status = render.status(of: chapter.id, in: bookID)
            var length: Double?
            if case .ready(_, let readyDuration)? = status { length = readyDuration }
            return PlayerChapter(id: chapter.id, title: chapter.title, number: offset + 1, status: status,
                                 duration: length, isFinished: finished.contains(chapter.id))
        }
        if list != chapters { chapters = list }
    }

    /// The chapter's title from the plan, else from the book's chapter detection.
    private func title(of chapterID: UUID) -> String? {
        if let chapter = plan?.chapters.first(where: { $0.id == chapterID }) { return chapter.title }
        guard let bookID = currentBookID, case .done(let result)? = library?.detections[bookID] else { return nil }
        return result.chapters.first { $0.stableID(bookID: bookID) == chapterID }?.title
    }

    private func setWaiting(_ waiting: Bool, progress: Double? = nil) {
        if isWaitingForRender != waiting { isWaitingForRender = waiting }
        let shown = waiting ? progress : nil
        if waitingProgress != shown { waitingProgress = shown }
    }

    private func stopPlayingState() {
        if isPlaying { isPlaying = false }
        sleepClockStop()
    }

    private func setLastBook(_ bookID: UUID) {
        lastBookID = bookID
        lastBookTitle = library?.book(bookID)?.metadata.title
        UserDefaults.standard.set(bookID.uuidString, forKey: Self.lastBookKey)
    }

    /// Forgets everything about the loaded book (not its saved state) and shows nothing loaded.
    private func clearBook() {
        pending = nil
        detectionWait = nil
        loadingChapterID = nil
        loadAutoplay = false
        loadedChapterID = nil
        loadedStatus = nil
        loadedTimings = nil
        loadedNeedsReload = false
        loadedAtEnd = false
        unloadedPosition = nil
        bookState = nil
        plan = nil
        planStatusKeys = nil
        currentBookID = nil
        currentChapterID = nil
        bookTitle = ""
        author = ""
        chapterTitle = ""
        cover = nil
        chapters = []
        stopPlayingState()
        setWaiting(false)
        elapsed = 0
        duration = 0
        errorMessage = nil
        engine?.volume = 1
    }

    private func nextToken() -> Int {
        token += 1
        return token
    }

    /// Continues the loaded book's current chapter: plays the loaded file, or starts the chapter again
    /// (rendering it when needed).
    private func resumeCurrent() {
        guard let chapterID = currentChapterID else { return }
        if loadingChapterID != nil {
            loadAutoplay = true
            if !isPlaying { isPlaying = true }
            return
        }
        if isWaitingForRender { return }
        if loadedChapterID == chapterID, let engine {
            if !isPlaying { isPlaying = true }
            sleepClockRun()
            errorMessage = nil
            guard loadedAtEnd else {
                engine.play()
                return
            }
            // The file played to its end, so the engine only plays again after a seek back: start it over.
            let token = self.token
            Task { [weak self] in
                await engine.seek(to: 0)
                guard let self, token == self.token, self.loadedChapterID == chapterID, self.isPlaying else { return }
                self.loadedAtEnd = false
                self.elapsed = engine.currentTime
                engine.play()
            }
            return
        }
        startChapter(chapterID, position: unloadedPosition, autoplay: true, token: nextToken())
    }

    // MARK: - Saving the position

    /// The text position in the current chapter: mapped from the engine's time through the chapter's timings,
    /// or (without timings) sentence 0 + raw seconds, which does not survive a voice change.
    private func currentPosition() -> PlaybackPosition? {
        guard let chapterID = currentChapterID else { return nil }
        if loadedChapterID == chapterID, loadingChapterID == nil, let engine {
            let seconds = max(0, engine.currentTime)
            guard let timings = loadedTimings else {
                return PlaybackPosition(chapterID: chapterID, sentenceIndex: 0, secondsIntoSentence: seconds)
            }
            var position = PositionMapper.position(at: seconds, timings: timings)
            position.chapterID = chapterID
            return position
        }
        if var position = unloadedPosition, position.chapterID == chapterID {
            position.savedAt = Date()
            return position
        }
        return PlaybackPosition(chapterID: chapterID)
    }

    /// Updates the loaded book's state with the current position and writes it.
    private func savePosition() {
        guard var state = bookState, state.bookID == currentBookID, let position = currentPosition() else { return }
        state.position = position
        bookState = state
        persist(state)
    }

    /// Writes the state after any save still running (detached, so `applicationWillTerminate` can wait for it).
    private func persist(_ state: BookPlaybackState) {
        guard let positionStore else { return }
        lastSave = Date()
        let previous = saveTask
        saveTask = Task.detached {
            await previous?.value
            do {
                try await positionStore.save(state)
            } catch {
                log.error("Saving the position failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Saves the position and waits (up to 2 s) for the write, since the process ends right after this.
    private func applicationWillTerminate() {
        savePosition()
        guard let task = saveTask else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await task.value
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

}
