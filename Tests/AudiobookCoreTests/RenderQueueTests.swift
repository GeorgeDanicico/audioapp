import Testing
import Foundation
@testable import AudiobookCore

// MARK: - Fakes

/// Writes a tiny file per paragraph and records the texts it was asked to speak, in order.
/// Every paragraph lasts 1 s; sentence k of a paragraph starts at 0.25 × k s.
/// With `wordOffsets`, every sentence has a one-letter word at each offset from its start.
/// Calls listed in `hold` (1-based call numbers) wait until `release` or until the calling task is cancelled.
actor FakeSynthesizer: ParagraphSynthesizing {
    static let duration = 1.0
    static let voice = "fake-voice"

    private(set) var calls: [String] = []
    private let hold: Set<Int>
    private var released: Set<Int> = []
    private var gates: [Int: CheckedContinuation<Void, Never>] = [:]
    private var heldCalls: Set<Int> = []
    private var heldWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]

    /// A call whose text contains this throws, as a speech engine would.
    private let failOn: String?

    private let wordOffsets: [Double]

    init(hold: Set<Int> = [], failOn: String? = nil, wordOffsets: [Double] = []) {
        self.hold = hold
        self.failOn = failOn
        self.wordOffsets = wordOffsets
    }

    func render(_ paragraph: CleanedParagraph, settings: RenderSettings, to fileURL: URL) async throws -> ParagraphAudio {
        calls.append(paragraph.text)
        if let failOn, paragraph.text.contains(failOn) { throw RenderError.speechFailed("The voice broke.") }
        let number = calls.count
        if hold.contains(number) {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    park(number, continuation)
                }
            } onCancel: {
                Task { await self.release(number) }
            }
            try Task.checkCancellation()
        }
        try Data("caf".utf8).write(to: fileURL)
        let offsets = paragraph.sentences.enumerated().map {
            let start = 0.25 * Double($0.offset)
            let words = wordOffsets.enumerated().map {
                WordTiming(location: 2 * $0.offset, length: 1, startSeconds: start + $0.element)
            }
            return SentenceTiming(index: $0.element.index, startSeconds: start, words: words.isEmpty ? nil : words)
        }
        return ParagraphAudio(duration: Self.duration, sentenceOffsets: offsets, voiceIdentifier: Self.voice)
    }

    private func park(_ number: Int, _ continuation: CheckedContinuation<Void, Never>) {
        heldCalls.insert(number)
        for waiter in heldWaiters.removeValue(forKey: number) ?? [] { waiter.resume() }
        if released.contains(number) { continuation.resume() } else { gates[number] = continuation }
    }

    /// Lets a held call carry on (also before it started).
    func release(_ number: Int) {
        released.insert(number)
        gates.removeValue(forKey: number)?.resume()
    }

    /// Returns once call `number` is being held.
    func waitUntilHeld(_ number: Int) async {
        if heldCalls.contains(number) { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            heldWaiters[number, default: []].append(continuation)
        }
    }
}

/// Writes the destination file and reports each part as `FakeSynthesizer.duration` long.
actor FakeAssembler: ChapterAssembling {
    struct Call: Sendable {
        var parts: [AssemblyPart]
        var metadata: ChapterAudioMetadata
        var destination: URL
    }

    private(set) var calls: [Call] = []

    func assemble(parts: [AssemblyPart], metadata: ChapterAudioMetadata, settings: RenderSettings,
                  to destination: URL) async throws -> AssembledChapter {
        calls.append(Call(parts: parts, metadata: metadata, destination: destination))
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("m4a".utf8).write(to: destination)
        var time = 0.0
        var starts: [Double] = []
        for part in parts {
            time += part.silenceBefore
            starts.append(time)
            time += FakeSynthesizer.duration
        }
        return AssembledChapter(duration: time, partStartSeconds: starts)
    }
}

// MARK: - Fixtures

/// A temporary Books folder and output folder, removed by `cleanup()`.
private struct Env {
    let root: URL
    var books: URL { root.appendingPathComponent("Books", isDirectory: true) }
    var output: URL { root.appendingPathComponent("Output", isDirectory: true) }

    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("render-queue-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("Output"),
                                                 withIntermediateDirectories: true)
    }

    func queue(_ book: TestBook, synthesizer: FakeSynthesizer, assembler: FakeAssembler = FakeAssembler(),
               hasOutput: Bool = true) -> RenderQueue {
        queue([book], synthesizer: synthesizer, assembler: assembler, hasOutput: hasOutput)
    }

    func queue(_ books: [TestBook], synthesizer: FakeSynthesizer, assembler: FakeAssembler = FakeAssembler(),
               hasOutput: Bool = true) -> RenderQueue {
        let documents = Dictionary(uniqueKeysWithValues: books.map { ($0.plan.bookID, $0.document) })
        let output = hasOutput ? self.output : nil
        return RenderQueue(booksDirectory: self.books,
                           outputDirectory: { output },
                           loadDocument: { id in
                               guard let document = documents[id] else { throw CocoaError(.fileNoSuchFile) }
                               return document
                           },
                           synthesizer: synthesizer, assembler: assembler)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// A book with one page per chapter: a heading line, then `paragraphs` two-sentence paragraphs.
private struct TestBook {
    var document: ExtractedDocument
    var plan: BookRenderPlan
    var tag: String

    var chapterIDs: [UUID] { plan.chapters.map(\.id) }

    init(tag: String, title: String = "Book", chapters: Int = 2, paragraphs: Int = 3,
         chapterTitles: [String]? = nil, emptyChapters: Set<Int> = [], extraParagraphs: [String] = []) {
        self.tag = tag
        var pages: [PageBuilder] = []
        var list: [Chapter] = []
        for c in 0..<chapters {
            var page = PageBuilder()
            page.heading("Chapter \(c + 1)", y: 80)
            var top = 130.0
            if !emptyChapters.contains(c) {
                for p in 0..<paragraphs {
                    top = page.paragraph(TestBook.lines(tag: tag, chapter: c, paragraph: p), top: top,
                                         firstLineIndent: 18, lastLineWidth: 120)
                    if p < extraParagraphs.count {
                        // Set as a subheading, so it stays a paragraph of its own.
                        page.heading(extraParagraphs[p], y: top + 15)
                        top += 45
                    }
                }
            }
            pages.append(page)
            list.append(Chapter(order: c, title: chapterTitles?[c] ?? "Chapter \(c + 1)",
                                start: TextPosition(pageIndex: c, lineIndex: 0),
                                end: TextPosition(pageIndex: c + 1, lineIndex: 0), headingLines: 1))
        }
        document = DocumentBuilder.document(layoutPages: pages)
        plan = BookRenderPlan(bookID: UUID(), bookTitle: title, author: "Ann Author", chapters: list,
                              settings: RenderSettings())
    }

    static func lines(tag: String, chapter: Int, paragraph: Int) -> [String] {
        ["\(tag) chapter \(chapter) part \(paragraph) starts. It goes on", "and it ends here now."]
    }

    /// What the queue should speak for a chapter: the title, then the paragraphs.
    func spoken(_ chapter: Int, paragraphs: Int = 3) -> [String] {
        ["Chapter \(chapter + 1)"] + (0..<paragraphs).map {
            TestBook.lines(tag: tag, chapter: chapter, paragraph: $0).joined(separator: " ")
        }
    }
}

/// Collects events until `done` says so, or until the timeout (then returns what arrived).
private func collect(_ stream: AsyncStream<RenderEvent>, timeout: Duration = .seconds(10),
                     until done: @escaping @Sendable ([RenderEvent]) -> Bool) async -> [RenderEvent] {
    await withTaskGroup(of: [RenderEvent]?.self) { group in
        group.addTask {
            var events: [RenderEvent] = []
            for await event in stream {
                events.append(event)
                if done(events) { break }
            }
            return events
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        var result: [RenderEvent] = []
        while let next = await group.next() {
            if let events = next {
                result = events
                break
            }
            group.cancelAll()  // timed out: the collector returns what it has
        }
        group.cancelAll()
        return result
    }
}

/// True once every listed chapter's latest event is ready or failed.
private func allTerminal(_ ids: [UUID]) -> @Sendable ([RenderEvent]) -> Bool {
    let wanted = Set(ids)
    return { events in
        var latest: [UUID: ChapterRenderStatus] = [:]
        for event in events where wanted.contains(event.chapterID) { latest[event.chapterID] = event.status }
        return wanted.allSatisfy { id in
            switch latest[id] {
            case .ready?, .failed?: true
            default: false
            }
        }
    }
}

private func waitUntilIdle(_ queue: RenderQueue) async {
    for _ in 0..<500 {
        if await !queue.isWorking { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

private func statuses(_ events: [RenderEvent], chapter: UUID) -> [ChapterRenderStatus] {
    events.filter { $0.chapterID == chapter }.map(\.status)
}

private func cachedFiles(_ env: Env, _ book: TestBook, chapter: UUID) -> [String] {
    let folder = RenderStore(booksDirectory: env.books).cacheDirectory(book.plan.bookID, chapterID: chapter)
    return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}

// MARK: - Tests

@Suite struct RenderQueueTests {
    @Test func rendersBooksAndChaptersInReadingOrder() async throws {
        let env = Env()
        defer { env.cleanup() }
        let a = TestBook(tag: "Alpha", title: "Book A", chapters: 2, paragraphs: 3)
        let b = TestBook(tag: "Beta", title: "Book B", chapters: 1, paragraphs: 3)
        let synth = FakeSynthesizer()
        let assembler = FakeAssembler()
        let queue = env.queue([a, b], synthesizer: synth, assembler: assembler)
        let stream = await queue.events()
        let cover = Data([0x89, 0x50, 0x4E, 0x47])

        await queue.enqueue(a.plan, coverImage: cover)
        await queue.enqueue(b.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(a.chapterIDs + b.chapterIDs))

        #expect(await synth.calls == a.spoken(0) + a.spoken(1) + b.spoken(0))

        // Status sequence of one chapter: queued, then one progress step per paragraph, then 1.0 and ready.
        let first = statuses(events, chapter: a.chapterIDs[0])
        let destination = env.output.appendingPathComponent("Book A/01 - Chapter 1.m4a")
        let progress = (0...4).map { ChapterRenderStatus.rendering(progress: Double($0) / 4.0 * 0.95) }
        #expect(first == [.queued] + progress + [.rendering(progress: 1.0), .ready(fileURL: destination, duration: 5.6)])

        // Silences: none before the title, heading pause after it, paragraph pause between paragraphs.
        let calls = await assembler.calls
        #expect(calls.count == 3)
        #expect(calls[0].parts.map(\.silenceBefore) == [0, 0.8, 0.4, 0.4])
        #expect(calls[0].parts.map(\.fileURL.lastPathComponent) == ["p0000.caf", "p0001.caf", "p0002.caf", "p0003.caf"])
        #expect(calls.map(\.destination.lastPathComponent) == ["01 - Chapter 1.m4a", "02 - Chapter 2.m4a",
                                                             "01 - Chapter 1.m4a"])
        #expect(calls[1].metadata == ChapterAudioMetadata(title: "Chapter 2", bookTitle: "Book A", author: "Ann Author",
                                                          trackNumber: 2, trackCount: 2, coverImage: cover))
        #expect(calls[2].metadata.coverImage == nil)

        for call in calls { #expect(FileManager.default.fileExists(atPath: call.destination.path)) }
        for id in a.chapterIDs { #expect(cachedFiles(env, a, chapter: id).isEmpty) }
        let all = await queue.statuses(bookID: a.plan.bookID)
        #expect(all.count == 2 && all.values.allSatisfy(\.isFinished))
        await waitUntilIdle(queue)
        #expect(await !queue.isWorking)
    }

    @Test func prioritizeInterruptsAtParagraphBoundary() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Gamma", chapters: 3, paragraphs: 2)
        let synth = FakeSynthesizer(hold: [2])  // chapter 1, first body paragraph
        let queue = env.queue(book, synthesizer: synth)
        let stream = await queue.events()
        let ids = book.chapterIDs

        await queue.enqueue(book.plan, coverImage: nil)
        await synth.waitUntilHeld(2)
        await queue.prioritize(bookID: book.plan.bookID, chapterID: ids[2])
        await synth.release(2)
        let events = await collect(stream, until: allTerminal(ids))

        // Chapter 1 keeps its finished paragraphs (title and the one in flight), chapter 3 runs, then the rest.
        let c1 = book.spoken(0, paragraphs: 2), c2 = book.spoken(1, paragraphs: 2), c3 = book.spoken(2, paragraphs: 2)
        #expect(await synth.calls == Array(c1[0...1]) + c3 + [c1[2]] + c2)
        let readyOrder = events.filter(\.status.isFinished).map(\.chapterID)
        #expect(readyOrder == [ids[2], ids[0], ids[1]])
        // The interrupted chapter goes back to queued.
        let first = statuses(events, chapter: ids[0])
        #expect(first.firstIndex(of: .queued) == 0)
        #expect(first.lastIndex(of: .queued).map { $0 > 0 } == true)
    }

    @Test func cancelAndWaitReturnsOnceTheRunningChapterStopped() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Gone", chapters: 2, paragraphs: 2)
        let synth = FakeSynthesizer(hold: [5])
        let queue = env.queue(book, synthesizer: synth)
        await queue.enqueue(book.plan, coverImage: nil)
        await synth.waitUntilHeld(5)

        await queue.cancelAndWait(bookID: book.plan.bookID)
        // Nothing may write the book's folder again after this.
        let folder = env.books.appendingPathComponent(book.plan.bookID.uuidString)
        try FileManager.default.removeItem(at: folder)
        await waitUntilIdle(queue)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(await synth.calls.count == 5)
    }

    @Test func audioItemsAreTheBookFolderUnlessAnotherBookSharesIt() async throws {
        let env = Env()
        defer { env.cleanup() }
        let a = TestBook(tag: "A", title: "Same", chapters: 1, paragraphs: 1, chapterTitles: ["From A"])
        let b = TestBook(tag: "B", title: "Same", chapters: 1, paragraphs: 1, chapterTitles: ["From B"])
        let store = LibraryStore(booksDirectory: env.books)
        let queue = env.queue([a, b], synthesizer: FakeSynthesizer())
        let folder = env.output.appendingPathComponent("Same")

        #expect(store.audioItems(for: a.plan.bookID).isEmpty)
        await queue.enqueue(a.plan, coverImage: nil)
        await waitUntilIdle(queue)
        #expect(store.audioItems(for: a.plan.bookID).map(\.path) == [folder.path])

        await queue.enqueue(b.plan, coverImage: nil)
        await waitUntilIdle(queue)
        #expect(store.audioItems(for: a.plan.bookID).map(\.lastPathComponent) == ["01 - From A.m4a"])

        try store.removeFiles(for: a.plan.bookID)
        #expect(store.audioItems(for: b.plan.bookID).map(\.path) == [folder.path])
    }

    @Test func cancelStopsAndForgetsQueuedChapters() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Delta", chapters: 3, paragraphs: 2)
        // Chapter 1 is calls 1–3; hold call 5, chapter 2's first body paragraph (its title is done).
        let synth = FakeSynthesizer(hold: [5])
        let queue = env.queue(book, synthesizer: synth)
        let ids = book.chapterIDs

        await queue.enqueue(book.plan, coverImage: nil)
        await synth.waitUntilHeld(5)
        await queue.cancel(bookID: book.plan.bookID)
        await waitUntilIdle(queue)

        #expect(await !queue.isWorking)
        #expect(await synth.calls.count == 5)
        let left = await queue.statuses(bookID: book.plan.bookID)
        #expect(left.keys.sorted() == [ids[0]])
        #expect(left[ids[0]]?.isFinished == true)
        #expect(cachedFiles(env, book, chapter: ids[1]) == ["p0000.caf"])

        // A cancelled plan is not resumed at launch.
        let synth2 = FakeSynthesizer()
        let relaunched = env.queue(book, synthesizer: synth2)
        await relaunched.resumeSavedPlans()
        #expect(await !relaunched.isWorking)
        #expect(await synth2.calls.isEmpty)

        // Enqueueing it again resumes from the cache: chapter 2 without its title, then chapter 3.
        let stream = await relaunched.events()
        await relaunched.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal([ids[1], ids[2]]))
        #expect(await synth2.calls == Array(book.spoken(1, paragraphs: 2).dropFirst()) + book.spoken(2, paragraphs: 2))
    }

    @Test func resumesAfterCrashFromLastFinishedParagraph() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Epsilon", chapters: 2, paragraphs: 3)
        let ids = book.chapterIDs

        // First run "crashes" while speaking the third paragraph of chapter 1: it never returns.
        let crashing = FakeSynthesizer(hold: [3])
        let first = env.queue(book, synthesizer: crashing)
        await first.enqueue(book.plan, coverImage: Data([1, 2, 3]))
        await crashing.waitUntilHeld(3)
        #expect(cachedFiles(env, book, chapter: ids[0]) == ["p0000.caf", "p0001.caf"])

        // Relaunch: a new queue over the same folder picks the plan up and speaks only what is left.
        let synth = FakeSynthesizer()
        let assembler = FakeAssembler()
        let second = env.queue(book, synthesizer: synth, assembler: assembler)
        let stream = await second.events()
        await second.resumeSavedPlans()
        let events = await collect(stream, until: allTerminal(ids))

        #expect(await synth.calls == Array(book.spoken(0).dropFirst(2)) + book.spoken(1))
        #expect(events.filter(\.status.isFinished).map(\.chapterID) == ids)
        let calls = await assembler.calls
        #expect(calls.first?.parts.count == 4)
        #expect(calls.first?.metadata.coverImage == Data([1, 2, 3]))
        #expect(FileManager.default.fileExists(atPath: RenderStore(booksDirectory: env.books)
            .timingsURL(book.plan.bookID, chapterID: ids[0]).path))

        // Let the abandoned first queue go.
        await first.cancel(bookID: book.plan.bookID)
        await waitUntilIdle(first)
        #expect(await crashing.calls.count == 3)
    }

    @Test func reEnqueueSkipsReadyChaptersAndSettingsChangeRerenders() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Zeta", chapters: 2, paragraphs: 2)
        let synth = FakeSynthesizer()
        let assembler = FakeAssembler()
        let queue = env.queue(book, synthesizer: synth, assembler: assembler)
        let stream = await queue.events()
        let ids = book.chapterIDs
        let perChapter = 3

        await queue.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal(ids))
        await waitUntilIdle(queue)
        #expect(await synth.calls.count == 2 * perChapter)

        // Same plan again: nothing to do.
        await queue.enqueue(book.plan, coverImage: nil)
        #expect(await !queue.isWorking)
        #expect(await synth.calls.count == 2 * perChapter)
        #expect(await queue.statuses(bookID: book.plan.bookID).values.allSatisfy(\.isFinished))

        // A deleted chapter file is rendered again; the other chapter is not.
        let second = try #require(await assembler.calls.last?.destination)
        try FileManager.default.removeItem(at: second)
        await queue.enqueue(book.plan, coverImage: nil)
        let rerun = await collect(stream, until: allTerminal([ids[1]]))
        #expect(!rerun.contains { $0.chapterID == ids[0] })
        await waitUntilIdle(queue)
        #expect(await synth.calls.count == 3 * perChapter)
        #expect(Array(await synth.calls.suffix(perChapter)) == book.spoken(1, paragraphs: 2))

        // New settings: every chapter is rendered again.
        var changed = book.plan
        changed.settings.speechRate = 0.6
        await queue.enqueue(changed, coverImage: nil)
        _ = await collect(stream, until: allTerminal(ids))
        await waitUntilIdle(queue)
        #expect(await synth.calls.count == 5 * perChapter)
    }

    @Test func timingsAreAbsoluteAndMonotonic() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Eta", chapters: 1, paragraphs: 2)
        let queue = env.queue(book, synthesizer: FakeSynthesizer())
        let stream = await queue.events()
        let id = book.chapterIDs[0]

        await queue.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal([id]))

        let url = RenderStore(booksDirectory: env.books).timingsURL(book.plan.bookID, chapterID: id)
        let timings = try JSONDecoder().decode(ChapterTimings.self, from: Data(contentsOf: url))
        // Title 0–1 s, 0.8 s pause, paragraph 1.8–2.8 s, 0.4 s pause, paragraph 3.2–4.2 s.
        // Each paragraph has two sentences, at +0 and +0.25 s.
        #expect(timings.chapterID == id)
        #expect(timings.voiceIdentifier == FakeSynthesizer.voice)
        #expect(abs(timings.duration - 4.2) < 1e-9)
        #expect(timings.sentences.map(\.index) == [0, 1, 2, 3])
        let expected = [1.8, 2.05, 3.2, 3.45]
        for (timing, value) in zip(timings.sentences, expected) { #expect(abs(timing.startSeconds - value) < 1e-9) }
        #expect(zip(timings.sentences, timings.sentences.dropFirst()).allSatisfy { $0.startSeconds <= $1.startSeconds })
    }

    @Test func wordsAreSavedInChapterTime() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Pi", chapters: 1, paragraphs: 2)
        // The first word is early and the third is out of order: both are moved up.
        let queue = env.queue(book, synthesizer: FakeSynthesizer(wordOffsets: [-0.1, 0.15, 0.1]))
        let stream = await queue.events()
        let id = book.chapterIDs[0]

        await queue.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal([id]))

        let timings = try #require(PositionMapper.loadTimings(booksDirectory: env.books, bookID: book.plan.bookID,
                                                              chapterID: id))
        #expect(timings.cleanerVersion == TextCleaner.version)
        // Two paragraphs, at 1.8 and 3.2 s, of two sentences each.
        #expect(timings.sentences.count == 4)
        for (sentence, start) in zip(timings.sentences, [1.8, 2.05, 3.2, 3.45]) {
            let words = try #require(sentence.words)
            #expect(words.map(\.location) == [0, 2, 4])
            #expect(words.map(\.length) == [1, 1, 1])
            for (word, expected) in zip(words, [start, start + 0.15, start + 0.15]) {
                #expect(abs(word.startSeconds - expected) < 1e-9)
            }
            #expect(words.first?.startSeconds == sentence.startSeconds)
        }
    }

    @Test func emptyChapterFailsAndTheNextOneRenders() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Theta", chapters: 2, paragraphs: 2, emptyChapters: [0])
        let synth = FakeSynthesizer()
        let queue = env.queue(book, synthesizer: synth)
        let stream = await queue.events()
        let ids = book.chapterIDs

        await queue.enqueue(book.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(ids))

        let message = try #require(RenderError.emptyChapter.errorDescription)
        #expect(statuses(events, chapter: ids[0]).last == .failed(message: message))
        #expect(statuses(events, chapter: ids[1]).last?.isFinished == true)
        #expect(await synth.calls == book.spoken(1, paragraphs: 2))
    }

    @Test func textWithNothingToSayIsLeftOut() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Nu", chapters: 1, paragraphs: 2, extraParagraphs: ["…", "”"])
        // One of each follows a paragraph, and stays a paragraph of its own after cleaning (which drops "}" and "***").
        let cleaned = BookImporter(booksDirectory: env.books).cleanedChapter(
            document: book.document, range: book.plan.chapters[0].range, bookID: book.plan.bookID,
            isBodyChapter: true, fallbackTitle: "Chapter 1")
        #expect(cleaned.paragraphs.map(\.text).filter { $0 == "…" || $0 == "”" } == ["…", "”"])

        let synth = FakeSynthesizer()
        let queue = env.queue(book, synthesizer: synth)
        let stream = await queue.events()
        await queue.enqueue(book.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(book.chapterIDs))

        #expect(statuses(events, chapter: book.chapterIDs[0]).last?.isFinished == true)
        #expect(await synth.calls == book.spoken(0, paragraphs: 2))
    }

    @Test func charactersWithNoSoundAreLeftOut() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Omicron", chapters: 1, paragraphs: 2, extraParagraphs: ["²", "ʼ"])
        // Both reach the queue as paragraphs of their own.
        let cleaned = BookImporter(booksDirectory: env.books).cleanedChapter(
            document: book.document, range: book.plan.chapters[0].range, bookID: book.plan.bookID,
            isBodyChapter: true, fallbackTitle: "Chapter 1")
        #expect(cleaned.paragraphs.map(\.text).filter { $0 == "²" || $0 == "ʼ" } == ["²", "ʼ"])

        let synth = FakeSynthesizer()
        let queue = env.queue(book, synthesizer: synth)
        let stream = await queue.events()
        await queue.enqueue(book.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(book.chapterIDs))

        #expect(statuses(events, chapter: book.chapterIDs[0]).last?.isFinished == true)
        #expect(await synth.calls == book.spoken(0, paragraphs: 2))
    }

    @Test func aSynthesisErrorFailsTheChapter() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Xi", chapters: 2, paragraphs: 2)
        let queue = env.queue(book, synthesizer: FakeSynthesizer(failOn: "chapter 0 part 1"))
        let stream = await queue.events()
        let ids = book.chapterIDs

        await queue.enqueue(book.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(ids))

        let message = try #require(RenderError.speechFailed("The voice broke.").errorDescription)
        #expect(statuses(events, chapter: ids[0]).last == .failed(message: message))
        #expect(statuses(events, chapter: ids[1]).last?.isFinished == true)
    }

    @Test func missingOutputFolderFailsEveryChapter() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Iota", chapters: 2, paragraphs: 1)
        let synth = FakeSynthesizer()
        let queue = env.queue(book, synthesizer: synth, hasOutput: false)
        let stream = await queue.events()

        await queue.enqueue(book.plan, coverImage: nil)
        let events = await collect(stream, until: allTerminal(book.chapterIDs))

        for id in book.chapterIDs {
            guard case .failed(let message)? = statuses(events, chapter: id).last else {
                Issue.record("chapter did not fail")
                continue
            }
            #expect(message.contains("audiobook folder"))
        }
        #expect(await synth.calls.isEmpty)
    }

    @Test func fileNamesAreSanitized() async throws {
        #expect(RenderFileNames.sanitize("Part 1/2: The\u{07}Start") == "Part 1-2- The Start")
        #expect(RenderFileNames.sanitize("..hidden  name ") == "hidden name")
        #expect(RenderFileNames.sanitize(" \n\t ") == "Untitled")
        #expect(RenderFileNames.sanitize(String(repeating: "a", count: 300)).count == RenderFileNames.maxLength)
        #expect(RenderFileNames.chapterFileName(trackNumber: 3, title: "A") == "03 - A.m4a")
        #expect(RenderFileNames.chapterFileName(trackNumber: 123, title: "A") == "123 - A.m4a")

        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Kappa", title: ".Secret/Book: Vol 1", chapters: 1, paragraphs: 1,
                            chapterTitles: ["Part 1/2: The\u{07}Start"])
        let assembler = FakeAssembler()
        let queue = env.queue(book, synthesizer: FakeSynthesizer(), assembler: assembler)
        let stream = await queue.events()
        await queue.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal(book.chapterIDs))

        let destination = try #require(await assembler.calls.first?.destination)
        #expect(destination.deletingLastPathComponent().lastPathComponent == "Secret-Book- Vol 1")
        #expect(destination.lastPathComponent == "01 - Part 1-2- The Start.m4a")
        #expect(destination.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
            == env.output.standardizedFileURL)
    }

    @Test func eventsReachEveryStream() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Lambda", chapters: 2, paragraphs: 1)
        let queue = env.queue(book, synthesizer: FakeSynthesizer())
        let one = await queue.events()
        let two = await queue.events()

        await queue.enqueue(book.plan, coverImage: nil)
        async let first = collect(one, until: allTerminal(book.chapterIDs))
        async let second = collect(two, until: allTerminal(book.chapterIDs))
        let (a, b) = await (first, second)

        #expect(!a.isEmpty)
        #expect(a == b)
    }

    @Test func statusesSurviveARelaunch() async throws {
        let env = Env()
        defer { env.cleanup() }
        let book = TestBook(tag: "Mu", chapters: 2, paragraphs: 1)
        let queue = env.queue(book, synthesizer: FakeSynthesizer())
        let stream = await queue.events()
        await queue.enqueue(book.plan, coverImage: nil)
        _ = await collect(stream, until: allTerminal(book.chapterIDs))
        let expected = await queue.statuses(bookID: book.plan.bookID)

        let synth = FakeSynthesizer()
        let relaunched = env.queue(book, synthesizer: synth)
        #expect(await relaunched.statuses(bookID: book.plan.bookID) == expected)
        await relaunched.resumeSavedPlans()
        #expect(await !relaunched.isWorking)
        #expect(await synth.calls.isEmpty)
        #expect(await relaunched.statuses(bookID: UUID()).isEmpty)
    }
}
