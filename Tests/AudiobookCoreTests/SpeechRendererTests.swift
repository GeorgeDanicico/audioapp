import AVFAudio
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

    @Test func rendersParagraphToCachedCAF() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = SpeechRenderer()
        let paragraph = Self.paragraph(startIndex: 4)
        #expect(paragraph.sentences.count == 3)
        let url = folder.appendingPathComponent("p0000.caf")
        let started = Date()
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
        #expect(audio.voiceIdentifier == VoiceCatalog.bestDefault()?.identifier)
        Self.checkOffsets(audio, paragraph)
        #expect(audio.sentenceOffsets[0].startSeconds < 0.5)
        print("SpeechRenderer: \(audio.voiceIdentifier) \(String(format: "%.2f", audio.duration)) s audio in "
              + "\(String(format: "%.2f", wall)) s, offsets \(audio.sentenceOffsets.map { String(format: "%.2f", $0.startSeconds) })")

        // No temp files left beside it.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names == ["p0000.caf"])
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
