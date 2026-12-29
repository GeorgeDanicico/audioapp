import Foundation

/// Renders the chapters of queued books, one paragraph at a time, in reading order.
///
/// - Order: books in the order they were enqueued, chapters in plan order; `prioritize` moves a chapter to the front.
/// - Files: finished chapters go to `<output>/<Book title>/NN - <Chapter title>.m4a`; working data lives in
///   `Books/<id>/render/` (plan, per-chapter state, paragraph cache) and `Books/<id>/timings/<chapterID>.json`.
/// - Resume: plans and finished paragraphs are saved as they happen; `resumeSavedPlans()` at launch carries on
///   from the last finished paragraph.
/// - Holds a `ProcessInfo` activity while working, so App Nap does not slow it down.
public actor RenderQueue {
    /// Loads a book's extracted document (the app stores it in its own format).
    public typealias DocumentLoader = @Sendable (UUID) throws -> ExtractedDocument

    /// One chapter of one book.
    private struct WorkItem: Hashable, Sendable {
        var bookID: UUID
        var chapterID: UUID
    }

    /// The chapter being rendered.
    private struct Running {
        var item: WorkItem
        var key: ChapterRenderKey
        var task: Task<Outcome, Never>
        /// Stop at the next paragraph boundary (prioritize, or the plan changed).
        var interruptRequested = false
        /// `cancel(bookID:)` stopped it.
        var cancelled = false
    }

    private enum Outcome: Sendable {
        case ready, failed, interrupted, cancelled, skipped
    }

    private let store: RenderStore
    private let booksDirectory: URL
    private let outputDirectory: @Sendable () -> URL?
    private let loadDocument: DocumentLoader
    private let synthesizer: any ParagraphSynthesizing
    private let assembler: any ChapterAssembling

    private var plans: [UUID: BookRenderPlan] = [:]
    private var covers: [UUID: Data] = [:]
    private var statusByBook: [UUID: [UUID: ChapterRenderStatus]] = [:]
    private var workOrder: [WorkItem] = []
    private var running: Running?
    private var worker: Task<Void, Never>?
    private var activity: (any NSObjectProtocol)?
    private var continuations: [UUID: AsyncStream<RenderEvent>.Continuation] = [:]
    /// The last document loaded, reused while the same book renders.
    private var documentCache: (bookID: UUID, document: ExtractedDocument)?

    /// - Parameters:
    ///   - booksDirectory: `Application Support/AudioApp/Books`; per-book working data goes in `<id>/`.
    ///   - outputDirectory: the user's audiobook folder (already security-scope accessed by the app), or nil when unset.
    public init(booksDirectory: URL, outputDirectory: @escaping @Sendable () -> URL?,
                loadDocument: @escaping DocumentLoader,
                synthesizer: any ParagraphSynthesizing, assembler: any ChapterAssembling) {
        self.booksDirectory = booksDirectory
        self.store = RenderStore(booksDirectory: booksDirectory)
        self.outputDirectory = outputDirectory
        self.loadDocument = loadDocument
        self.synthesizer = synthesizer
        self.assembler = assembler
    }

    /// A new stream of status changes. Every stream gets every event from the moment it is created.
    public func events() -> AsyncStream<RenderEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: RenderEvent.self)
        let id = UUID()
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeContinuation(id) }
        }
        return stream
    }

    /// Saves the plan (replacing an earlier one for the book) and queues every chapter that is not already
    /// rendered with the same settings and range. Starts working if idle.
    public func enqueue(_ plan: BookRenderPlan, coverImage: Data?) {
        let bookID = plan.bookID
        plans[bookID] = plan
        covers[bookID] = coverImage
        try? store.savePlan(SavedRenderPlan(plan: plan, cancelled: false, savedAt: Date()))
        try? store.saveCover(coverImage, bookID: bookID)

        let output = outputDirectory()
        let planIDs = Set(plan.chapters.map(\.id))
        var statuses = (statusByBook[bookID] ?? [:]).filter { planIDs.contains($0.key) }
        // The book's chapters are queued again below, in plan order, at the end of the work order.
        workOrder.removeAll { $0.bookID == bookID }

        var running = self.running
        for (index, chapter) in plan.chapters.enumerated() {
            let item = WorkItem(bookID: bookID, chapterID: chapter.id)
            let key = makeKey(plan: plan, index: index)
            if let ready = readyChapter(bookID: bookID, chapterID: chapter.id, key: key, plan: plan,
                                        index: index, output: output) {
                setStatus(.ready(fileURL: ready.fileURL, duration: ready.duration), for: item, in: &statuses)
                continue
            }
            if let current = running, current.item == item, !current.cancelled, !current.interruptRequested {
                if current.key == key { continue }  // already rendering this exact chapter
                running?.interruptRequested = true
            }
            workOrder.append(item)
            setStatus(.queued, for: item, in: &statuses)
        }
        // A rendering chapter that left the plan stops at its next paragraph boundary.
        if let current = running, current.item.bookID == bookID, !planIDs.contains(current.item.chapterID) {
            running?.interruptRequested = true
        }
        self.running = running
        statusByBook[bookID] = statuses
        startIfIdle()
    }

    /// Moves a queued chapter to the front; if another chapter is rendering it finishes its current paragraph first.
    public func prioritize(bookID: UUID, chapterID: UUID) {
        let item = WorkItem(bookID: bookID, chapterID: chapterID)
        guard let index = workOrder.firstIndex(of: item) else { return }
        workOrder.remove(at: index)
        if let current = running, current.item != item, !current.cancelled, !current.interruptRequested {
            running?.interruptRequested = true
            // The interrupted chapter carries on right after the prioritized one.
            workOrder.removeAll { $0 == current.item }
            workOrder.insert(current.item, at: 0)
        }
        workOrder.insert(item, at: 0)
    }

    /// Stops rendering the book and forgets its queued chapters. Finished chapter files stay;
    /// the paragraph cache stays so a later enqueue resumes.
    public func cancel(bookID: UUID) {
        workOrder.removeAll { $0.bookID == bookID }
        if let current = running, current.item.bookID == bookID, !current.cancelled {
            running?.cancelled = true
            current.task.cancel()
        }
        if let statuses = statusByBook[bookID] {
            statusByBook[bookID] = statuses.filter { $0.value.isFinished }
        }
        if var saved = store.loadPlan(bookID) {
            saved.cancelled = true
            try? store.savePlan(saved)
        }
    }

    /// Like `cancel(bookID:)`, but returns only once the book's running chapter has stopped, so nothing writes
    /// the book's files any more. Call before deleting them.
    public func cancelAndWait(bookID: UUID) async {
        let current = running?.item.bookID == bookID ? running?.task : nil
        cancel(bookID: bookID)
        _ = await current?.value
    }

    /// Current status of every chapter in the book's saved plan (finished ones included, also after a relaunch).
    public func statuses(bookID: UUID) -> [UUID: ChapterRenderStatus] {
        if let statuses = statusByBook[bookID] { return statuses }
        guard let saved = store.loadPlan(bookID) else { return [:] }
        var statuses: [UUID: ChapterRenderStatus] = [:]
        for chapter in saved.plan.chapters {
            if let ready = store.loadState(bookID, chapterID: chapter.id)?.ready,
               FileManager.default.fileExists(atPath: ready.fileURL.path) {
                statuses[chapter.id] = .ready(fileURL: ready.fileURL, duration: ready.duration)
            }
        }
        statusByBook[bookID] = statuses
        return statuses
    }

    /// Call once at launch: reloads saved plans and queues their unfinished chapters.
    public func resumeSavedPlans() {
        for saved in store.allPlans() where !saved.cancelled && plans[saved.plan.bookID] == nil {
            enqueue(saved.plan, coverImage: store.loadCover(saved.plan.bookID))
        }
    }

    /// True while a chapter is being rendered.
    public var isWorking: Bool { worker != nil }

    // MARK: - Work loop

    private func startIfIdle() {
        guard worker == nil, !workOrder.isEmpty else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Rendering audiobook chapters")
        worker = Task { await self.runLoop() }
    }

    private func runLoop() async {
        while !workOrder.isEmpty {
            let item = workOrder.removeFirst()
            guard let plan = plans[item.bookID],
                  let index = plan.chapters.firstIndex(where: { $0.id == item.chapterID }) else { continue }
            let key = makeKey(plan: plan, index: index)
            let task = Task { await self.render(item: item, plan: plan, index: index, key: key) }
            running = Running(item: item, key: key, task: task)
            let outcome = await task.value
            running = nil
            if outcome == .interrupted, workOrder.contains(item) {
                emit(.queued, for: item)
            }
        }
        // No suspension between the empty check and here, so an enqueue cannot slip through unseen.
        worker = nil
        documentCache = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    /// Renders one chapter. Runs in its own task so `cancel(bookID:)` can stop just this chapter.
    private func render(item: WorkItem, plan: BookRenderPlan, index: Int, key: ChapterRenderKey) async -> Outcome {
        let chapter = plan.chapters[index]
        do {
            guard let output = outputDirectory() else {
                throw RenderError.outputFolderUnavailable("No audiobook folder is set.")
            }
            let destination = RenderFileNames.chapterFileURL(output: output, bookTitle: plan.bookTitle,
                                                             trackNumber: key.trackNumber, chapterTitle: chapter.title)
            if let ready = readyChapter(bookID: item.bookID, chapterID: item.chapterID, key: key, plan: plan,
                                        index: index, output: output) {
                // Finished meanwhile (for example a prioritize raced with assembly).
                emit(.ready(fileURL: ready.fileURL, duration: ready.duration), for: item)
                return .skipped
            }
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
            } catch {
                throw RenderError.outputFolderUnavailable(error.localizedDescription)
            }

            let paragraphs = try Signposts.signposter.withIntervalSignpost("Clean") {
                try speakList(for: chapter, bookID: item.bookID)
            }
            var state = store.loadState(item.bookID, chapterID: item.chapterID) ?? ChapterRenderState(key: key)
            if state.key != key {
                store.removeCache(item.bookID, chapterID: item.chapterID)
                state = ChapterRenderState(key: key)
            }
            state.ready = nil
            let cache = store.cacheDirectory(item.bookID, chapterID: item.chapterID)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)

            func isDone(_ i: Int) -> Bool {
                state.paragraphs[i] != nil
                    && FileManager.default.fileExists(atPath: store.paragraphURL(item.bookID, chapterID: item.chapterID, index: i).path)
            }
            var done = paragraphs.indices.filter(isDone).count
            let total = paragraphs.count
            emit(.rendering(progress: Double(done) / Double(total) * 0.95), for: item)

            for (i, paragraph) in paragraphs.enumerated() where !isDone(i) {
                try Task.checkCancellation()
                if running?.interruptRequested == true { return .interrupted }
                let url = store.paragraphURL(item.bookID, chapterID: item.chapterID, index: i)
                let audio: ParagraphAudio
                do {
                    let signpostID = Signposts.signposter.makeSignpostID()
                    let signpost = Signposts.signposter.beginInterval("Speak paragraph", id: signpostID)
                    defer { Signposts.signposter.endInterval("Speak paragraph", signpost) }
                    audio = try await synthesizer.render(paragraph, settings: plan.settings, to: url)
                }
                // State may have changed during the await: save first (the audio is good), then look again.
                state.paragraphs[i] = audio
                try store.saveState(state, bookID: item.bookID, chapterID: item.chapterID)
                done += 1
                try Task.checkCancellation()
                if running?.interruptRequested == true { return .interrupted }
                emit(.rendering(progress: Double(done) / Double(total) * 0.95), for: item)
            }

            // Assemble.
            var parts: [AssemblyPart] = []
            var audios: [ParagraphAudio] = []
            for i in paragraphs.indices {
                guard let audio = state.paragraphs[i] else { throw RenderError.speechFailed("A paragraph is missing.") }
                let silence = i == 0 ? plan.settings.leadInSilence : (paragraphs[i - 1].isHeading ? plan.settings.headingPause
                                                                       : plan.settings.paragraphPause)
                parts.append(AssemblyPart(fileURL: store.paragraphURL(item.bookID, chapterID: item.chapterID, index: i),
                                          silenceBefore: silence))
                audios.append(audio)
            }
            let metadata = ChapterAudioMetadata(title: chapter.title, bookTitle: plan.bookTitle, author: plan.author,
                                                trackNumber: key.trackNumber, trackCount: key.trackCount,
                                                coverImage: covers[item.bookID])
            let assembled: AssembledChapter
            do {
                let signpostID = Signposts.signposter.makeSignpostID()
                let signpost = Signposts.signposter.beginInterval("Assemble", id: signpostID)
                defer { Signposts.signposter.endInterval("Assemble", signpost) }
                assembled = try await assembler.assemble(parts: parts, metadata: metadata, settings: plan.settings,
                                                          to: destination)
            }
            // The file is complete: finish the bookkeeping even if a cancel arrived meanwhile.
            if running?.cancelled != true { emit(.rendering(progress: 1.0), for: item) }

            var sentences: [SentenceTiming] = []
            var last = 0.0
            for (i, audio) in audios.enumerated() {
                let start = i < assembled.partStartSeconds.count ? assembled.partStartSeconds[i] : last
                for offset in audio.sentenceOffsets {
                    last = max(last, start + offset.startSeconds)
                    // Words move with their sentence, in order and never before it.
                    var lastWord = last
                    let words = offset.words?.map { word in
                        lastWord = max(lastWord, start + word.startSeconds)
                        return WordTiming(location: word.location, length: word.length, startSeconds: lastWord)
                    }
                    sentences.append(SentenceTiming(index: offset.index, startSeconds: last, words: words))
                }
            }
            let voice = audios.first?.voiceIdentifier ?? key.voice
            try store.saveTimings(ChapterTimings(chapterID: chapter.id, voiceIdentifier: voice,
                                                 duration: assembled.duration, sentences: sentences,
                                                 cleanerVersion: TextCleaner.version),
                                  bookID: item.bookID)
            state.paragraphs = [:]
            state.ready = ReadyChapter(fileURL: destination, duration: assembled.duration)
            try store.saveState(state, bookID: item.bookID, chapterID: item.chapterID)
            store.removeCache(item.bookID, chapterID: item.chapterID)
            emit(.ready(fileURL: destination, duration: assembled.duration), for: item)
            return .ready
        } catch {
            if Task.isCancelled || running?.cancelled == true { return .cancelled }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            emit(.failed(message: message), for: item)
            return .failed
        }
    }

    /// The spoken chapter title followed by the cleaned paragraphs, leaving out any with nothing speakable.
    private func speakList(for chapter: Chapter, bookID: UUID) throws -> [CleanedParagraph] {
        let document: ExtractedDocument
        if let cached = documentCache, cached.bookID == bookID {
            document = cached.document
        } else {
            document = try loadDocument(bookID)
            documentCache = (bookID, document)
        }
        let cleaned = BookImporter(booksDirectory: booksDirectory).cleanedChapter(
            document: document, range: chapter.range, bookID: bookID,
            isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)
        let body = cleaned.paragraphs.filter(\.text.isSpeakable)
        guard !body.isEmpty else { throw RenderError.emptyChapter }
        let title = cleaned.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? chapter.title : cleaned.title
        if !title.isSpeakable { return body }
        return [CleanedParagraph(text: title, sentences: [], isHeading: true)] + body
    }

    // MARK: - Helpers

    private func makeKey(plan: BookRenderPlan, index: Int) -> ChapterRenderKey {
        let chapter = plan.chapters[index]
        let voice = VoiceCatalog.resolve(plan.settings.voiceIdentifier)?.identifier ?? plan.settings.voiceIdentifier ?? ""
        return ChapterRenderKey(settings: plan.settings, range: chapter.range, title: chapter.title,
                                trackNumber: index + 1, trackCount: plan.chapters.count,
                                cleanerVersion: TextCleaner.version, voice: voice,
                                shaperVersion: plan.settings.shapeText ? SpeechTextShaper.version : 0,
                                engineVersion: KokoroVoices.isKokoro(voice) ? KokoroEngine.version : 0)
    }

    /// The finished file of the chapter when it was made with the same key and is still where it belongs.
    private func readyChapter(bookID: UUID, chapterID: UUID, key: ChapterRenderKey, plan: BookRenderPlan,
                              index: Int, output: URL?) -> ReadyChapter? {
        guard let state = store.loadState(bookID, chapterID: chapterID), state.key == key,
              let ready = state.ready,
              FileManager.default.fileExists(atPath: ready.fileURL.path) else { return nil }
        if let output {
            let expected = RenderFileNames.chapterFileURL(output: output, bookTitle: plan.bookTitle,
                                                          trackNumber: key.trackNumber,
                                                          chapterTitle: plan.chapters[index].title)
            guard expected.standardizedFileURL.path == ready.fileURL.standardizedFileURL.path else { return nil }
        }
        return ready
    }

    private func setStatus(_ status: ChapterRenderStatus, for item: WorkItem,
                           in statuses: inout [UUID: ChapterRenderStatus]) {
        let changed = statuses[item.chapterID] != status
        statuses[item.chapterID] = status
        if changed { broadcast(RenderEvent(bookID: item.bookID, chapterID: item.chapterID, status: status)) }
    }

    private func emit(_ status: ChapterRenderStatus, for item: WorkItem) {
        var statuses = statusByBook[item.bookID] ?? [:]
        setStatus(status, for: item, in: &statuses)
        statusByBook[item.bookID] = statuses
    }

    private func broadcast(_ event: RenderEvent) {
        for continuation in continuations.values { continuation.yield(event) }
    }

    private func removeContinuation(_ id: UUID) {
        continuations[id] = nil
    }
}

extension String {
    /// Whether there is anything to say: at least one letter or number that has a sound. Speech engines fail on
    /// text such as "}", "²" or "ʼ".
    var isSpeakable: Bool { contains { ($0.isLetter || $0.isNumber) && !$0.isRaisedOrModifier } }
}

extension Character {
    /// A superscript or subscript digit, or a modifier letter such as "ʼ" or "ⁿ": it has no sound of its own.
    var isRaisedOrModifier: Bool {
        guard let scalar = unicodeScalars.first else { return false }
        switch scalar.value {
        case 0xB2, 0xB3, 0xB9, 0x2070...0x209F: return true
        default: return scalar.properties.generalCategory == .modifierLetter
        }
    }
}
