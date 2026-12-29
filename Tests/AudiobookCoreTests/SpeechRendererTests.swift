import AVFAudio
import Synchronization
import Testing
import Foundation
@testable import AudiobookCore

/// Pure sentence-timing math (no voice needed).
@Suite struct SpeechRendererTimingTests {
    typealias W = SpeechRenderer.WordMark

    static func paragraph(_ text: String, startIndex: Int = 0) -> CleanedParagraph {
        SentenceSplitter().split(DraftParagraph(text: text), startIndex: startIndex)
    }

    @Test func locatesSentencesInOrder() {
        let p = Self.paragraph("It was late. It was late. The end came.")
        #expect(p.sentences.count == 3)
        #expect(SpeechRenderer.sentenceStarts(text: p.text, sentences: p.sentences) == [0, 13, 26])
    }

    @Test func estimatesSentencesThatAreNotInTheText() {
        let text = "Alpha beta gamma. Delta epsilon zeta."
        let sentences = [Sentence(index: 0, text: "Alpha beta gamma.", chunks: []),
                         Sentence(index: 1, text: "Changed by cleanup!", chunks: []),
                         Sentence(index: 2, text: "Delta epsilon zeta.", chunks: [])]
        let starts = SpeechRenderer.sentenceStarts(text: text, sentences: sentences)
        #expect(starts[0] == 0)
        #expect(starts[1] >= 17 && starts[1] <= 18)
        #expect(starts[2] == 18)
    }

    @Test func timesEachSentenceByItsFirstWordMarker() {
        let p = Self.paragraph("One two. Three four. Five six.", startIndex: 7)
        let marks = [W(location: 0, seconds: 0.1), W(location: 4, seconds: 0.4), W(location: 9, seconds: 1.0),
                     W(location: 15, seconds: 1.3), W(location: 21, seconds: 2.0), W(location: 26, seconds: 2.3)]
        let offsets = SpeechRenderer.sentenceOffsets(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                                     duration: 3)
        #expect(offsets == [SentenceTiming(index: 7, startSeconds: 0.1), SentenceTiming(index: 8, startSeconds: 1.0),
                            SentenceTiming(index: 9, startSeconds: 2.0)])
    }

    @Test func interpolatesSentencesWithoutMarkers() {
        // 3 sentences of 10 UTF-16 units each; only the first and last have markers.
        let text = "Aaaa bbbb. Cccc dddd. Eeee ffff."
        let p = Self.paragraph(text)
        let offsets = SpeechRenderer.sentenceOffsets(text: text, sentences: p.sentences,
                                                     wordMarkers: [W(location: 0, seconds: 0), W(location: 22, seconds: 2.2)],
                                                     duration: 3)
        #expect(offsets.count == 3)
        #expect(abs(offsets[1].startSeconds - 1.1) < 0.001)
        // No markers at all: spread over the duration by position.
        let none = SpeechRenderer.sentenceOffsets(text: text, sentences: p.sentences, wordMarkers: [], duration: 3.2)
        #expect(zip(none.map(\.startSeconds), [0, 1.1, 2.2]).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func offsetsAreMonotonicAndClamped() {
        let p = Self.paragraph("One two. Three four. Five six.")
        // Out-of-order and past-the-end markers.
        let marks = [W(location: 0, seconds: 0.5), W(location: 9, seconds: 0.2), W(location: 21, seconds: 9)]
        let offsets = SpeechRenderer.sentenceOffsets(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                                     duration: 3)
        #expect(offsets.map(\.startSeconds) == [0.5, 0.5, 3])
    }

    /// Markers on each space-separated word of `text`, one every 0.5 s, as Apple voices report them.
    static func marks(_ text: String) -> [W] {
        var location = 0
        return text.split(separator: " ").enumerated().map { i, word in
            defer { location += word.utf16.count + 1 }
            return W(location: location, length: word.utf16.count, seconds: Double(i) * 0.5)
        }
    }

    @Test func mapsMarkersOfShapedTextToTheDisplayedWords() {
        let p = Self.paragraph("She paid $20k for it. It was fine.")
        let shaped = SpeechTextShaper.shape(p)
        #expect(shaped.text == "She paid 20 thousand dollars for it. It was fine.")
        let words = SpeechRenderer.wordTimings(text: shaped.text, sentences: p.sentences,
                                               wordMarkers: Self.marks(shaped.text), shapeText: true)
        // "$20k" owns "20 thousand dollars" and starts with "20".
        #expect(words == [
            [WordTiming(location: 0, length: 3, startSeconds: 0), WordTiming(location: 4, length: 4, startSeconds: 0.5),
             WordTiming(location: 9, length: 4, startSeconds: 1), WordTiming(location: 14, length: 3, startSeconds: 2.5),
             WordTiming(location: 18, length: 3, startSeconds: 3)],
            [WordTiming(location: 0, length: 2, startSeconds: 3.5), WordTiming(location: 3, length: 3, startSeconds: 4),
             WordTiming(location: 7, length: 5, startSeconds: 4.5)],
        ])
    }

    @Test func takesOneMarkerForEachSpaceSeparatedWord() {
        let p = Self.paragraph("ins-and-outs and the in-the-know crowd")
        // As Eloquence reports them: one marker for each part of a compound, here one every 0.5 s.
        let parts = [(0, 3), (4, 3), (8, 4), (13, 3), (17, 3), (21, 2), (24, 3), (28, 4), (33, 5)]
        let marks = parts.enumerated().map { W(location: $1.0, length: $1.1, seconds: Double($0) * 0.5) }
        let words = SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                               shapeText: true)
        #expect(words == [[WordTiming(location: 0, length: 12, startSeconds: 0),
                           WordTiming(location: 13, length: 3, startSeconds: 1.5),
                           WordTiming(location: 17, length: 3, startSeconds: 2),
                           WordTiming(location: 21, length: 11, startSeconds: 2.5),
                           WordTiming(location: 33, length: 5, startSeconds: 4)]])
    }

    @Test func ignoresMarkersOutsideTheText() {
        let p = Self.paragraph("One two.")
        let outside = [W(location: NSNotFound, length: 3, seconds: 0), W(location: 4, length: 5, seconds: 0),
                       W(location: -1, length: 2, seconds: 0), W(location: 0, length: 0, seconds: 0)]
        #expect(SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences, wordMarkers: outside,
                                           shapeText: true) == nil)
        #expect(SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences, wordMarkers: [],
                                           shapeText: true) == nil)
        let words = SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences,
                                               wordMarkers: outside + [W(location: 4, length: 4, seconds: 1)],
                                               shapeText: true)
        #expect(words == [[WordTiming(location: 4, length: 4, startSeconds: 1)]])
    }

    @Test func dropsMarkersThatCameAfterTheirChunk() {
        typealias A = SpeechRenderer.ArrivedMark
        /// Two chunks of 100 frames, with two words each; `chunkStarts` says when each marker arrived.
        func seconds(_ chunkStarts: [Int]) -> [Double] {
            let marks = zip(chunkStarts, [(0, 0), (4, 50), (9, 0), (15, 60)])
                .map { A(location: $1.0, length: 3, frame: $1.1, chunkStart: $0) }
            return SpeechRenderer.wordMarks(marks, frames: 200, sampleRate: 10).map(\.seconds)
        }
        #expect(seconds([0, 0, 100, 100]) == [0, 5, 10, 16])
        #expect(seconds([0, 100, 100, 100]) == []) // one came with the second chunk
        #expect(seconds([100, 100, 100, 100]) == [])
        #expect(seconds([0, 0, 100, 200]) == [0, 5, 10]) // one came after all the audio
        #expect(seconds([200, 200, 200, 200]) == [])
        #expect(SpeechRenderer.wordMarks([], frames: 200, sampleRate: 10).isEmpty)
        // On time, but past the end, as a premium voice reports now and then.
        #expect(SpeechRenderer.wordMarks([A(location: 0, length: 3, frame: 205, chunkStart: 0)], frames: 200,
                                         sampleRate: 10).map(\.seconds) == [20.5])
    }

    /// The markers of a Siri voice on an idle machine: the text ranges repeat and go back, the times do not.
    @Test func keepsMarkersWhoseTextRangesGoBack() throws {
        let p = Self.paragraph("It was built in 1984. The family lived there for many years.")
        let raw = [(0, 2, 0), (3, 3, 10560), (7, 5, 18240), (13, 2, 32640), (16, 2, 38400), (13, 8, 54720),
                   (22, 3, 100_800), (26, 6, 109_440), (33, 5, 127_680)]
        let marks = SpeechRenderer.wordMarks(raw.map { .init(location: $0.0, length: $0.1, frame: $0.2, chunkStart: 0) },
                                             frames: 264_733, sampleRate: 48000)
        #expect(marks.map(\.seconds) == raw.map { Double($0.2) / 48000 })
        let offsets = SpeechRenderer.sentenceOffsets(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                                     duration: 5.52)
        #expect(offsets.map(\.startSeconds) == [0, 2.1])
        let words = try #require(SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                                            shapeText: true))
        #expect(words.map { $0.map(\.location) } == [[0, 3, 7, 13, 16], [0, 4, 11]])
        #expect(words.map { $0.map(\.startSeconds) } == [[0, 0.22, 0.38, 0.68, 0.8], [2.1, 2.28, 2.66]])
    }

    @Test func timesOnlyTheFirstWordOfAMarkedPhrase() {
        let p = Self.paragraph("Mary saw the dog. The cat saw the bird.")
        // Two phrases: "Mary saw the dog." and, after "The cat", "saw the bird."
        let marks = [W(location: 0, length: 17, seconds: 0), W(location: 18, length: 3, seconds: 1),
                     W(location: 22, length: 3, seconds: 1.5), W(location: 26, length: 13, seconds: 2)]
        let words = SpeechRenderer.wordTimings(text: p.text, sentences: p.sentences, wordMarkers: marks,
                                               shapeText: true)
        // The second "The" and "saw" are not taken for the ones inside the first phrase.
        #expect(words == [[WordTiming(location: 0, length: 4, startSeconds: 0)],
                          [WordTiming(location: 0, length: 3, startSeconds: 1),
                           WordTiming(location: 4, length: 3, startSeconds: 1.5),
                           WordTiming(location: 8, length: 3, startSeconds: 2)]])
    }

    @Test func noticesLostMarkers() {
        func lacks(_ text: String, _ marks: [W]) -> Bool {
            SpeechRenderer.lacksLastMarker(text: text, wordMarkers: marks)
        }
        let text = "One two. Three four."
        #expect(!lacks(text, Self.marks(text)))
        #expect(lacks(text, Self.marks(text).dropLast()))
        #expect(lacks(text, []))
        #expect(lacks(text, [W(location: NSNotFound, length: 3, seconds: 0)]))
        // Punctuation is not always marked, and is not needed; a marker may start inside the last word.
        #expect(!lacks("The end \u{2014}", [W(location: 4, length: 3, seconds: 1)]))
        #expect(!lacks("Born (there).", [W(location: 6, length: 5, seconds: 1)]))
        #expect(!lacks("***", []))
        // One marker for a phrase that ends with the last word.
        let phrase = "Mary walked to the station."
        #expect(!lacks(phrase, [W(location: 0, length: 27, seconds: 0)]))
        #expect(lacks(phrase, [W(location: 0, length: 18, seconds: 0)]))
        #expect(lacks(phrase, [W(location: NSNotFound, length: NSNotFound, seconds: 0)]))
    }

    @Test func trimmingShiftsAndClampsWords() {
        func word(_ seconds: Double) -> WordTiming { WordTiming(location: 0, length: 1, startSeconds: seconds) }
        let timings = [SentenceTiming(index: 0, startSeconds: 0.3, words: [word(0.1), word(1), word(9)]),
                       SentenceTiming(index: 1, startSeconds: 2, words: [word(1.5)]),
                       SentenceTiming(index: 2, startSeconds: 2.5)]
        #expect(SpeechRenderer.shifted(timings, by: 0.5, duration: 3) == [
            SentenceTiming(index: 0, startSeconds: 0, words: [word(0), word(0.5), word(3)]),
            SentenceTiming(index: 1, startSeconds: 1.5, words: [word(1.5)]),
            SentenceTiming(index: 2, startSeconds: 2),
        ])
    }

    @Test func noSentencesGiveNoOffsets() {
        #expect(SpeechRenderer.sentenceOffsets(text: "Chapter One", sentences: [],
                                               wordMarkers: [W(location: 0, seconds: 0)], duration: 1).isEmpty)
    }
}

/// Real speech. Runs on the main actor (the synthesizer calls back on the main thread; awaiting frees it).
@MainActor
@Suite(.serialized, .enabled(if: VoiceCatalog.bestDefault() != nil))
struct SpeechRendererTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static let text = "The rain had stopped by morning. Mary walked to the station, counting the puddles as she went. "
        + "Nobody else was on the platform."

    static func paragraph(_ text: String = text, startIndex: Int = 0) -> CleanedParagraph {
        SentenceSplitter().split(DraftParagraph(text: text), startIndex: startIndex)
    }

    /// Format and length of a cached file.
    static func inspect(_ url: URL) throws -> (format: AVAudioFormat, seconds: Double) {
        let file = try AVAudioFile(forReading: url)
        return (file.fileFormat, Double(file.length) / file.fileFormat.sampleRate)
    }

    static func checkOffsets(_ audio: ParagraphAudio, _ paragraph: CleanedParagraph) {
        #expect(audio.sentenceOffsets.map(\.index) == paragraph.sentences.map(\.index))
        #expect((audio.sentenceOffsets.first?.startSeconds ?? 0) >= 0)
        for (a, b) in zip(audio.sentenceOffsets, audio.sentenceOffsets.dropFirst()) {
            #expect(a.startSeconds < b.startSeconds)
        }
        #expect(audio.sentenceOffsets.allSatisfy { $0.startSeconds <= audio.duration })
    }

    /// Whether the system sends word markers for a voice, asked without the renderer. On GitHub's runners none
    /// arrived. A few tries, as a full thread pool loses markers. Nil when the voice is gone: a new machine may
    /// replace it while the tests run.
    static func sendsWordMarkers(_ identifier: String) async throws -> Bool? {
        guard let voice = AVSpeechSynthesisVoice(identifier: identifier) else { return nil }
        for _ in 0..<5 {
            let synthesizer = AVSpeechSynthesizer()
            let words = countWords(synthesizer, voice)
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(50))
                if words.count.withLock({ $0 }) > 0 { return true }
            }
        }
        return false
    }

    private final class WordCount: Sendable {
        let count = Mutex(0)
    }

    /// Not isolated, as the callbacks do not come on the main thread.
    private nonisolated static func countWords(_ synthesizer: AVSpeechSynthesizer,
                                               _ voice: AVSpeechSynthesisVoice) -> WordCount {
        let words = WordCount()
        let utterance = AVSpeechUtterance(string: "The rain had stopped.")
        utterance.voice = voice
        synthesizer.write(utterance, toBufferCallback: { _ in }, toMarkerCallback: { markers in
            let new = markers.count { $0.mark == .word }
            words.count.withLock { $0 += new }
        })
        return words
    }

    /// The words of each sentence read back as `expected`, in order and within the sentence's time. With a voice that
    /// sends no word markers there must be no words at all, rather than guessed ones.
    static func checkWords(_ audio: ParagraphAudio, _ paragraph: CleanedParagraph, _ expected: [[String]]) async throws {
        guard let sendsMarkers = try await sendsWordMarkers(audio.voiceIdentifier) else {
            print("SpeechRenderer: \(audio.voiceIdentifier) is no longer installed, words not checked")
            return
        }
        guard sendsMarkers else {
            print("SpeechRenderer: the system sends no word markers for \(audio.voiceIdentifier), words not checked")
            #expect(audio.sentenceOffsets.allSatisfy { $0.words == nil })
            return
        }
        let shown = zip(audio.sentenceOffsets, paragraph.sentences).map { timing, sentence in
            (timing.words ?? []).map {
                (sentence.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length))
            }
        }
        #expect(shown == expected)
        let times = audio.sentenceOffsets.flatMap { $0.words ?? [] }.map(\.startSeconds)
        #expect(times == times.sorted())
        #expect(Set(times).count > 1)
        #expect(times.allSatisfy { $0 <= audio.duration })
        #expect(audio.sentenceOffsets.allSatisfy { timing in
            (timing.words ?? []).allSatisfy { $0.startSeconds >= timing.startSeconds }
        })
    }

    @Test func rendersParagraphToCachedCAF() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let paragraph = Self.paragraph(startIndex: 4)
        #expect(paragraph.sentences.count == 3)
        let url = folder.appendingPathComponent("p0000.caf")
        let started = Date()
        let defaultBefore = VoiceCatalog.bestDefault()?.identifier
        let audio = try await renderer.render(paragraph, settings: RenderSettings(), to: url)
        let wall = Date().timeIntervalSince(started)

        let (format, seconds) = try Self.inspect(url)
        let asbd = format.streamDescription.pointee
        #expect(asbd.mFormatID == kAudioFormatLinearPCM)
        #expect(asbd.mBitsPerChannel == 16)
        #expect(asbd.mFormatFlags & kAudioFormatFlagIsFloat == 0)
        #expect(asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0)
        #expect(format.channelCount == 1)
        #expect(format.sampleRate == 22050)
        #expect(abs(seconds - audio.duration) <= 0.05)
        #expect(audio.duration > 2 && audio.duration < 20)
        // A new machine may still be installing voices, so the default can change while speaking.
        #expect([defaultBefore, VoiceCatalog.bestDefault()?.identifier].contains(audio.voiceIdentifier))
        Self.checkOffsets(audio, paragraph)
        #expect(audio.sentenceOffsets[0].startSeconds < 0.5)
        print("SpeechRenderer: \(audio.voiceIdentifier) \(String(format: "%.2f", audio.duration)) s audio in "
              + "\(String(format: "%.2f", wall)) s, offsets \(audio.sentenceOffsets.map { String(format: "%.2f", $0.startSeconds) })")

        // No temp files left beside it.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names == ["p0000.caf"])

        try await Self.checkWords(audio, paragraph,
                                  paragraph.sentences.map { $0.text.split(separator: " ").map(String.init) })
        // A token that is spoken as several words ("20 thousand dollars") stays one displayed word.
        let money = Self.paragraph("She paid $20k for it. Then she left.")
        let paid = try await renderer.render(money, settings: RenderSettings(shapeText: true),
                                             to: folder.appendingPathComponent("money.caf"))
        try await Self.checkWords(paid, money, [["She", "paid", "$20k", "for", "it."], ["Then", "she", "left."]])
    }

    /// Fills the thread pool that carries the markers, so that the first attempt gets the audio without them.
    @Test func keepsWordTimesWhenTheMachineIsBusy() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let paragraph = Self.paragraph()
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
            Task.detached(priority: .medium) { usleep(1_500_000) }
        }
        let busy = try await renderer.render(paragraph, settings: RenderSettings(),
                                             to: folder.appendingPathComponent("busy.caf"))
        try await Self.checkWords(busy, paragraph,
                                  paragraph.sentences.map { $0.text.split(separator: " ").map(String.init) })
        #expect(abs(try Self.inspect(folder.appendingPathComponent("busy.caf")).seconds - busy.duration) <= 0.05)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["busy.caf"])
    }

    @Test func rendersTitleOnlyParagraph() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let title = CleanedParagraph(text: "Chapter Seven", sentences: [], isHeading: true)
        let url = folder.appendingPathComponent("title.caf")
        let audio = try await SpeechRenderer().render(title, settings: RenderSettings(), to: url)
        #expect(audio.sentenceOffsets.isEmpty)
        #expect(audio.duration > 0.3)
        #expect(abs(try Self.inspect(url).seconds - audio.duration) <= 0.05)
    }

    @Test func rendersTwiceOnOneInstanceAndOverwrites() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let paragraph = Self.paragraph()
        let url = folder.appendingPathComponent("p0001.caf")
        let first = try await renderer.render(paragraph, settings: RenderSettings(), to: url)
        let second = try await renderer.render(paragraph, settings: RenderSettings(), to: url)
        #expect(abs(first.duration - second.duration) < 0.01) // synthesis is deterministic
        #expect(abs(try Self.inspect(url).seconds - second.duration) <= 0.05)
        Self.checkOffsets(second, paragraph)

        // A different rate and sample rate on the same instance.
        let slowURL = folder.appendingPathComponent("slow.caf")
        let slow = try await renderer.render(paragraph, settings: RenderSettings(speechRate: 0.4, sampleRate: 16000),
                                             to: slowURL)
        let (format, seconds) = try Self.inspect(slowURL)
        #expect(format.sampleRate == 16000)
        #expect(abs(seconds - slow.duration) <= 0.05)
        #expect(slow.duration > first.duration)
    }

    @Test func serializesConcurrentCalls() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let a = Self.paragraph(startIndex: 0)
        let b = Self.paragraph("A short second paragraph. It has two sentences.", startIndex: 3)
        async let first = renderer.render(a, settings: RenderSettings(), to: folder.appendingPathComponent("a.caf"))
        async let second = renderer.render(b, settings: RenderSettings(), to: folder.appendingPathComponent("b.caf"))
        let (ra, rb) = try await (first, second)
        Self.checkOffsets(ra, a)
        Self.checkOffsets(rb, b)
        #expect(abs(try Self.inspect(folder.appendingPathComponent("a.caf")).seconds - ra.duration) <= 0.05)
        #expect(abs(try Self.inspect(folder.appendingPathComponent("b.caf")).seconds - rb.duration) <= 0.05)
    }

    static var longText: String {
        Array(repeating: "The old lighthouse keeper climbed the stairs again, slowly, one step at a time, "
              + "while the storm went on outside and the sea kept beating against the rocks below.", count: 40)
            .joined(separator: " ")
    }

    @Test func cancellationStopsQuicklyAndNextRenderWorks() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let url = folder.appendingPathComponent("long.caf")
        let long = Self.paragraph(Self.longText)
        let task = Task { @MainActor in try await renderer.render(long, settings: RenderSettings(), to: url) }
        try await Task.sleep(for: .milliseconds(300))
        let cancelledAt = Date()
        task.cancel()
        let result = await task.result
        let stopTime = Date().timeIntervalSince(cancelledAt)
        #expect(stopTime < 1)
        print("SpeechRenderer: cancellation stopped after \(String(format: "%.3f", stopTime)) s")
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(!FileManager.default.fileExists(atPath: url.path))

        let paragraph = Self.paragraph()
        let next = folder.appendingPathComponent("next.caf")
        let audio = try await renderer.render(paragraph, settings: RenderSettings(), to: next)
        #expect(abs(try Self.inspect(next).seconds - audio.duration) <= 0.05)
        Self.checkOffsets(audio, paragraph)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["next.caf"])
    }

    @Test func watchdogTimesOutWithoutLeakingIntoNextRender() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let paragraph = Self.paragraph()
        let reference = try await renderer.render(paragraph, settings: RenderSettings(),
                                                  to: folder.appendingPathComponent("ref.caf"))

        renderer.watchdogOverride = 0.2
        await #expect(throws: RenderError.speechTimedOut(seconds: 0.2)) {
            try await renderer.render(Self.paragraph(Self.longText), settings: RenderSettings(),
                                      to: self.folder.appendingPathComponent("long.caf"))
        }
        renderer.watchdogOverride = nil

        let after = try await renderer.render(paragraph, settings: RenderSettings(),
                                              to: folder.appendingPathComponent("after.caf"))
        #expect(abs(after.duration - reference.duration) < 0.01)
        #expect(after.sentenceOffsets == reference.sentenceOffsets)
    }

    @Test func unknownVoiceFallsBackToBestDefault() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = RenderSettings(voiceIdentifier: "com.example.no-such-voice")
        let audio = try await SpeechRenderer().render(Self.paragraph("Hello there."), settings: settings,
                                                      to: folder.appendingPathComponent("v.caf"))
        #expect(audio.voiceIdentifier == VoiceCatalog.bestDefault()?.identifier)
    }

    @Test func emptyParagraphFails() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: RenderError.self) {
            try await SpeechRenderer().render(CleanedParagraph(text: "  ", sentences: []), settings: RenderSettings(),
                                              to: self.folder.appendingPathComponent("e.caf"))
        }
    }
}
