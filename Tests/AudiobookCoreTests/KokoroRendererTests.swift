import AVFAudio
import Testing
import Foundation
@testable import AudiobookCore

@Suite struct KokoroVoicesTests {
    @Test func identifiersArePrefixedAndUnique() {
        let ids = KokoroVoices.all.map(\.identifier)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0.hasPrefix(KokoroVoices.identifierPrefix) })
        #expect(KokoroVoices.all.allSatisfy { $0.engine == .kokoro })
        #expect(ids.first == KokoroVoices.defaultIdentifier)
    }

    @Test func packNames() {
        #expect(KokoroVoices.packName("kokoro.af_heart") == "af_heart")
        #expect(KokoroVoices.packName("kokoro.") == nil)
        #expect(KokoroVoices.packName("com.apple.voice.premium.en-US.Ava") == nil)
        #expect(KokoroVoices.packName(nil) == nil)
    }

    @Test func speedFollowsTheSpeechRate() {
        #expect(KokoroVoices.speed(forRate: 0.5) == 1)
        #expect(abs(KokoroVoices.speed(forRate: 0.4) - 0.8) < 0.0001)
        #expect(abs(KokoroVoices.speed(forRate: 0.6) - 1.2) < 0.0001)
        #expect(KokoroVoices.speed(forRate: 0) == 0.5)
        #expect(KokoroVoices.speed(forRate: 1) == 2)
    }

    @Test func catalogResolvesKokoroIdentifiers() {
        #expect(VoiceCatalog.resolve("kokoro.bf_emma")?.name == "Emma")
        #expect(VoiceCatalog.resolve("kokoro.bf_emma")?.engine == .kokoro)
        // A Kokoro voice no longer offered falls back to the default Kokoro voice, never to an Apple voice.
        #expect(VoiceCatalog.resolve("kokoro.zz_gone")?.identifier == KokoroVoices.defaultIdentifier)
    }

    @Test func resolvingInAListKeepsTheEngine() {
        let apple = VoiceInfo(identifier: "com.apple.voice.premium.en-US.Ava", name: "Ava", language: "en-US",
                              quality: .premium)
        let list = KokoroVoices.all + [apple]
        #expect(VoiceCatalog.resolve(apple.identifier, in: list) == apple)
        #expect(VoiceCatalog.resolve("kokoro.am_michael", in: list)?.name == "Michael")
        #expect(VoiceCatalog.resolve("kokoro.missing", in: list)?.identifier == KokoroVoices.defaultIdentifier)
        #expect(VoiceCatalog.resolve("kokoro.af_heart", in: [apple]) == nil)
    }
}

@Suite struct VoiceRouterTests {
    /// Records which synthesizer got the paragraph.
    final class Recorder: ParagraphSynthesizing {
        let name: String
        init(_ name: String) { self.name = name }
        func render(_ paragraph: CleanedParagraph, settings: RenderSettings, to fileURL: URL) async throws -> ParagraphAudio {
            ParagraphAudio(duration: 1, sentenceOffsets: [], voiceIdentifier: name)
        }
    }

    @Test func routesByVoice() async throws {
        let router = VoiceRouter(apple: Recorder("apple"), kokoro: Recorder("kokoro"))
        let p = CleanedParagraph(text: "Hello.", sentences: [])
        let url = URL(fileURLWithPath: "/dev/null")
        func engine(_ voice: String?) async throws -> String {
            try await router.render(p, settings: RenderSettings(voiceIdentifier: voice), to: url).voiceIdentifier
        }
        #expect(try await engine("kokoro.af_heart") == "kokoro")
        #expect(try await engine("com.apple.voice.premium.en-US.Ava") == "apple")
        #expect(try await engine(nil) == "apple")  // plans saved before Kokoro existed
    }
}

@Suite struct KokoroRendererHelperTests {
    @Test func joinsSentencesWithGapsAndTimesEachOne() {
        let pieces = [KokoroRenderer.Piece(sentenceIndex: 4, samples: [1, 1]),
                      KokoroRenderer.Piece(sentenceIndex: 5, samples: []),
                      KokoroRenderer.Piece(sentenceIndex: 6, samples: [1, 1, 1])]
        let joined = KokoroRenderer.join(pieces, sampleRate: 10, gap: 0.5)
        #expect(joined.samples == [1, 1, 0, 0, 0, 0, 0, 1, 1, 1])
        #expect(joined.offsets == [SentenceTiming(index: 4, startSeconds: 0),
                                   SentenceTiming(index: 5, startSeconds: 0.2),
                                   SentenceTiming(index: 6, startSeconds: 0.7)])
    }

    @Test func titleWithoutSentencesGetsNoOffsets() {
        let joined = KokoroRenderer.join([KokoroRenderer.Piece(sentenceIndex: nil, samples: [1])], sampleRate: 10, gap: 1)
        #expect(joined.samples == [1])
        #expect(joined.offsets.isEmpty)
    }

    @Test func speakItemsFollowTheSentences() {
        let p = SentenceSplitter().split(DraftParagraph(
            text: "The first sentence has some words. The second one has a few more words."), startIndex: 3)
        #expect(KokoroRenderer.speakItems(p).map(\.sentenceIndexes) == [[3], [4]])
        let title = CleanedParagraph(text: "Chapter One", sentences: [], isHeading: true)
        #expect(KokoroRenderer.speakItems(title)
                == [.init(parts: [.init(sentenceIndex: nil, text: "Chapter One", chunks: [])])])
    }

    @Test func shortSentencesAreSpokenTogether() {
        // Chapter 8 of a real book: "Look at me." alone came out flat.
        let p = SentenceSplitter().split(DraftParagraph(text: "It was my dream to have one of these cars of my "
            + "own, because they sent such a strong signal that you made it. You’re smart. You’re rich. "
            + "You have taste. You’re important. Look at me."), startIndex: 0)
        #expect(KokoroRenderer.speakItems(p).map(\.sentenceIndexes) == [[0], [1, 2, 3, 4, 5]])
    }

    @Test func groupsShortRunsAndAttachesALoneShortSentence() {
        let g = KokoroRenderer.groups(wordCounts:)
        #expect(g([10, 12]) == [0..<1, 1..<2])
        #expect(g([10, 3, 12]) == [0..<2, 2..<3])           // joins the one before
        #expect(g([3, 12]) == [0..<2])                      // or, first, the one after
        #expect(g([38, 3, 12]) == [0..<1, 1..<3])           // the one before is too long
        #expect(g([10, 2, 3, 2, 12]) == [0..<1, 1..<4, 4..<5])
        #expect(g([45, 3, 45]) == [0..<1, 1..<2, 2..<3])    // nowhere to go
        #expect(g([3]) == [0..<1])
        #expect(g([]) == [])
    }

    @Test func splitsAGroupAtThePausesNearestTheExpectedStarts() {
        let rate = 1000
        func sound(_ n: Int) -> [Float] { [Float](repeating: 0.3, count: n) }
        func pause(_ n: Int) -> [Float] { [Float](repeating: 0, count: n) }
        // Three sentences of equal weight; a short in-word gap (50 ms) must not count as a sentence pause.
        let samples = sound(300) + pause(50) + sound(300) + pause(300) + sound(500) + pause(200) + sound(400)
        let starts = KokoroRenderer.sentenceStarts(samples, sampleRate: rate, weights: [10, 7, 6])
        #expect(starts == [0, 950 - 15, 1650 - 15])
        // Without pauses the starts follow the weights.
        #expect(KokoroRenderer.sentenceStarts(sound(1000), sampleRate: rate, weights: [1, 3]) == [0, 250])
        #expect(KokoroRenderer.sentenceStarts(sound(100), sampleRate: rate, weights: [5]) == [0])
    }

    @Test func sentenceStartsFromKokoroDurations() {
        // BOS, "a. b! c", EOS: the second sentence starts at "b" (token 4), the third at "c" (token 7),
        // after the frames of every token before them.
        let durations: [Int32] = [5, 2, 3, 1, 4, 6, 1, 2, 9]
        #expect(KokoroRenderer.sentenceStartFrames(phonemes: "a. b! c", durations: durations, sentences: 3)
                == [11, 22])
        // Closing quotes after the period, and an ellipsis.
        #expect(KokoroRenderer.sentenceStartFrames(phonemes: "a.” b… c", durations: [Int32](repeating: 1, count: 10),
                                                   sentences: 3) == [5, 8])
        // A comma, or a period inside a word, is no sentence end.
        #expect(KokoroRenderer.sentenceStartFrames(phonemes: "a, b.c d. e", durations: [Int32](repeating: 1, count: 13),
                                                   sentences: 2) == [11])
        // Tokens that do not line up, or the wrong number of ends: nil.
        #expect(KokoroRenderer.sentenceStartFrames(phonemes: "a. b", durations: [1, 1, 1], sentences: 2) == nil)
        #expect(KokoroRenderer.sentenceStartFrames(phonemes: "a. b. c", durations: [Int32](repeating: 1, count: 9),
                                                   sentences: 2) == nil)
    }

    @Test func joinTimesEverySentenceOfAGroup() {
        let pieces = [KokoroRenderer.Piece(sentences: [1, 2], starts: [0, 2], samples: [1, 1, 1, 1]),
                      KokoroRenderer.Piece(sentenceIndex: 3, samples: [1])]
        let joined = KokoroRenderer.join(pieces, sampleRate: 10, gap: 0.5)
        #expect(joined.offsets == [SentenceTiming(index: 1, startSeconds: 0),
                                   SentenceTiming(index: 2, startSeconds: 0.2),
                                   SentenceTiming(index: 3, startSeconds: 0.9)])
    }

    @Test func joinShiftsWordsByThePreviousPieceAndTheGap() {
        func word(_ location: Int, _ start: Double) -> WordTiming {
            WordTiming(location: location, length: 2, startSeconds: start)
        }
        let pieces = [KokoroRenderer.Piece(sentenceIndex: 1, samples: [1, 1, 1, 1], words: [[word(0, 0), word(3, 0.25)]]),
                      // The first word of sentence 3 is timed just before the sentence.
                      KokoroRenderer.Piece(sentences: [2, 3], starts: [0, 5], samples: [Float](repeating: 1, count: 8),
                                           words: [[word(0, 0.125)], [word(0, 0.5), word(3, 0.75)]]),
                      KokoroRenderer.Piece(sentenceIndex: 4, samples: [1])]
        let joined = KokoroRenderer.join(pieces, sampleRate: 8, gap: 0.5)
        // Piece 2 starts after 4 samples and a gap of 4: at 1 s.
        #expect(joined.offsets == [
            SentenceTiming(index: 1, startSeconds: 0, words: [word(0, 0), word(3, 0.25)]),
            SentenceTiming(index: 2, startSeconds: 1, words: [word(0, 1.125)]),
            SentenceTiming(index: 3, startSeconds: 1.625, words: [word(0, 1.625), word(3, 1.75)]),
            SentenceTiming(index: 4, startSeconds: 2.5),
        ])
    }

    @Test func partsKeepTheDisplayedText() {
        let p = SentenceSplitter().split(DraftParagraph(text: "He paid $20k for it. Look at me."), startIndex: 0)
        let parts = KokoroRenderer.speakItems(SpeechTextShaper.shape(p), displayed: p).flatMap(\.parts)
        #expect(parts.map(\.text) == ["He paid 20 thousand dollars for it.", "Look at me."])
        #expect(parts.map(\.displayed) == ["He paid $20k for it.", "Look at me."])
    }

    @Test func sentencesLeftOutOfACallStartWithTheNextSpokenOne() {
        let starts = KokoroRenderer.startsForAll
        #expect(starts([0, 40], [true, false, true], 90) == [0, 40, 40])
        #expect(starts([0], [false, true, false], 90) == [0, 0, 90])
        #expect(starts([0, 40], [true, true], 90) == [0, 40])
    }

    @Test func speakableTextHasALetterOrANumber() {
        #expect(["a", "7", "é", "} x"].allSatisfy { $0.isSpeakable })
        #expect(!["", " ", "}", "***", "…", ".”"].contains { $0.isSpeakable })
    }

    @Test func raisedAndModifierCharactersAloneAreNotSpeakable() {
        #expect(!["²", "³", "¹", "⁶", "₂", "ʼ", "ⁿ", "(²)"].contains { $0.isSpeakable })
        #expect(["①", "❶", "ⓐ", "Ⅳ", "½", "ª", "m²", "Hawaiʼi"].allSatisfy { $0.isSpeakable })
    }

    @Test func compatibilityLettersAndDigitsBecomePlain() {
        let prepare = KokoroRenderer.prepareText
        #expect(["①", "❶", "➀", "⓫", "ⓐ", "Ⓐ", "Ⅳ", "１"].map(prepare) == ["1", "1", "1", "11", "a", "A", "IV", "1"])
        // Enclosed ones do not merge with their neighbors; full-width ones and ligatures stay together.
        #expect(prepare("see line 5① for it") == "see line 5 1 for it")
        #expect(prepare("5❶ and ②0") == "5 1 and 2 0")
        #expect(prepare("①②③") == "1 2 3")
        #expect(prepare("１２") == "12")
        #expect(prepare("ﬁnd") == "find")
        let kept = "½ ¼ 1ª 2º x² CO₂ 5"
        #expect(prepare(kept) == kept)
    }

    @Test func trimKeepsAShortMarginAroundTheSound() {
        let rate = 1000
        let samples = [Float](repeating: 0, count: 100) + [0.5, -0.5] + [Float](repeating: 0, count: 100)
        let trimmed = KokoroRenderer.trim(samples, sampleRate: rate)
        #expect(trimmed.count == 15 + 2 + 40)
        #expect(KokoroRenderer.trim([0, 0.001, 0], sampleRate: rate).isEmpty)
    }

    @Test func saintBeforeANameButNotAfterAStreet() {
        #expect(KokoroRenderer.prepareText(" The lights of St. Ives. ") == "The lights of Saint Ives.")
        #expect(KokoroRenderer.prepareText("She lived on Main St. and walked.") == "She lived on Main St. and walked.")
    }

    @Test func accentedAndNonLatinLettersBecomePlainLatin() {
        let prepare = KokoroRenderer.prepareText
        #expect(prepare("A café by Dvořák.") == "A cafe by Dvorak.")
        #expect(prepare("Dvor\u{30C}a\u{301}k") == "Dvorak")  // decomposed
        #expect(prepare("The word λόγος.") == "The word logos.")
        #expect(prepare("Søren, Łódź, Đorđe, Straße, Ægir and cœur.")
                == "Soren, Lodz, Dorde, Strasse, AEgir and coeur.")
        // Punctuation and quotes are left as they are.
        let punctuated = "“Yes,” she said — ‘no’… «maybe»; it’s 5° − 2."
        #expect(prepare(punctuated) == punctuated)
        // An all-caps "ST." is "St." once shaped, so it is still read "Saint".
        #expect(prepare(SpeechTextShaper.shape("ST. JOHN THE BAPTIST", isHeading: true)) == "Saint John the Baptist.")
    }

    @Test func microUnitsAreNotReadAsMilliUnits() {
        let prepare = KokoroRenderer.prepareText
        #expect(prepare("5 μm, 10µg and 3 μs.") == "5 micrometers, 10 micrograms and 3 microseconds.")
        #expect(prepare("Measured in μm (2 μL).") == "Measured in micrometers (2 microliters).")
    }

    @Test func writesCacheAtTheRequestedRate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroCache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("p0000.caf")
        let tone = (0..<24_000).map { Float(sin(Double($0) * 0.05)) * 0.3 }  // 1 s at 24 kHz
        let duration = try KokoroRenderer.writeCache(tone, sourceRate: 24_000, sampleRate: 22_050, to: url)
        #expect(abs(duration - 1) < 0.01)
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 22_050)
        #expect(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16)
        #expect(abs(Double(file.length) / 22_050 - 1) < 0.01)
        // Overwrites in place.
        _ = try KokoroRenderer.writeCache(Array(tone.prefix(12_000)), sourceRate: 24_000, sampleRate: 24_000, to: url)
        #expect(try AVAudioFile(forReading: url).length == 12_000)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".tmp.caf") }
        #expect(leftovers.isEmpty)
    }
}

@Suite struct KokoroSpokenWordsTests {
    /// Runs `spokenWords` on passes of phonemes, each token lasting one frame of 0.1 s, and gives each word as
    /// "text@frame". The 50 ms delay is added back.
    private func words(_ passes: [String], _ text: String, phonemes: String? = nil, trimmed: Range<Int> = 0..<100_000,
                       counts: [String: Int] = [:]) async -> [String]? {
        let ids: [Int32] = passes.flatMap { [0] + $0.map { $0 == " " ? 16 : 50 } + [0] }
        return await KokoroRenderer.spokenWords(
            inputIds: ids, durations: [Int32](repeating: 1, count: ids.count),
            phonemes: phonemes ?? passes.joined(separator: " "), normalizedText: text, samplesPerFrame: 100,
            trimmed: trimmed, sampleRate: 1000, groupCount: { word in
                if counts[word] == nil { Issue.record("Asked about \(word)") }
                return counts[word] ?? 0
            })?.map { "\($0.text)@\(Int((($0.startSeconds + KokoroRenderer.wordDelay) * 10).rounded()))" }
    }

    @Test func oneGroupPerWord() async {
        #expect(await words(["ðə kæt sæt."], "The cat sat.") == ["The@1", "cat@4", "sat.@8"])
        // A dash alone is a group and a word without a letter.
        #expect(await words(["kæt — sæt"], "cat — sat") == ["cat@1", "sat@7"])
    }

    @Test func durationsDelayAndTrimmedPartGiveTheTime() async {
        func starts(trimmed: Range<Int>) async -> [Double]? {
            await KokoroRenderer.spokenWords(
                inputIds: [0, 50, 51, 16, 52, 0], durations: [3, 2, 4, 1, 5, 2], phonemes: "aɪ ɡ", normalizedText: "I go",
                samplesPerFrame: 100, trimmed: trimmed, sampleRate: 1000, groupCount: { _ in 0 })?.map(\.startSeconds)
        }
        // Frames 3 and 10, less 50 ms and the 200 samples cut.
        #expect(await starts(trimmed: 200..<1700) == [0.05, 0.75])
        // Never outside the audio.
        #expect(await starts(trimmed: 290..<800) == [0, 0.51])
    }

    @Test func openingQuoteAloneIsNoWord() async {
        #expect(await words(["“ aɪ noʊ,”"], "“I know,”") == ["“I@3", "know,”@6"])
    }

    @Test func wordsOfSeveralGroups() async {
        #expect(await words(["ðə jˈu ˈɛs wˈʌn"], "The US won", counts: ["US": 2]) == ["The@1", "US@4", "won@12"])
        #expect(await words(["ə stˈeɪt ʌv ðə ˈɑɹt læb."], "A state-of-the-art lab.", counts: ["state-of-the-art": 4])
                == ["A@1", "state-of-the-art@3", "lab.@21"])
    }

    @Test func plainWordsAreNotLookedUp() async {
        // `words` records an issue when "ip", "Don’t" or "it." is asked about.
        #expect(await words(["dˈoʊnt ˈɪp jˈu ˈɛs ɪt."], "“Don’t ip US it.”", counts: ["US": 2])
                == ["“Don’t@1", "ip@8", "US@12", "it.”@20"])
    }

    @Test func severalPasses() async {
        // The second pass begins with its own 0 id, and no space.
        #expect(await words(["hi ðɛɹ.", "ɡoʊ."], "Hi there. Go.") == ["Hi@1", "there.@4", "Go.@10"])
    }

    @Test func nilWhenTheCountsDoNotMatch() async {
        // Words against groups: too few, too many, and a lookup that failed.
        #expect(await words(["ə bi si"], "a b") == nil)
        #expect(await words(["ə"], "a b") == nil)
        #expect(await words(["ə jˈu ˈɛs"], "a US", counts: ["US": 3]) == nil)
        #expect(await words(["ə jˈu ˈɛs"], "a US", counts: ["US": 0]) == nil)
        // Ids against groups.
        #expect(await words(["ə bi"], "a b c", phonemes: "ə bi si") == nil)
        #expect(await KokoroRenderer.spokenWords(
            inputIds: [0, 50, 0], durations: [1, 1], phonemes: "ə", normalizedText: "a", samplesPerFrame: 1,
            trimmed: 0..<3, sampleRate: 1, groupCount: { _ in 1 }) == nil)
    }
}

/// Real Kokoro synthesis. Runs when the model is already downloaded for tests
/// (`~/Library/Application Support/AudioApp/Models/Kokoro`), or with `KOKORO_TESTS=1`, which downloads it
/// (`KokoroDownload.Route.downloadBytes`) first. A plain `swift test` never starts the download.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["KOKORO_TESTS"] == "1"
    || FileManager.default.fileExists(atPath: KokoroEngine.defaultDirectory.appendingPathComponent("installed.json").path)))
struct KokoroRendererIntegrationTests {
    static let fortyWords = "The ferry left the harbour early that morning, and nobody on the deck said a word "
        + "while the grey water slid past the long stone wall, the old light and the boats that were still "
        + "coming in from the night."

    @Test func rendersAParagraphWithExactSentenceTimes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroRender-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraph = SentenceSplitter().split(
            DraftParagraph(text: "The ferry left at 7:45. Nobody spoke until the boats came in. It was quiet."),
            startIndex: 10)
        let settings = RenderSettings(voiceIdentifier: "kokoro.af_heart", sampleRate: 22_050)
        let audio = try await KokoroRenderer().render(paragraph, settings: settings, to: folder.appendingPathComponent("p.caf"))
        #expect(audio.voiceIdentifier == "kokoro.af_heart")
        #expect(audio.duration > 3)
        #expect(audio.sentenceOffsets.map(\.index) == [10, 11, 12])
        #expect(audio.sentenceOffsets.first?.startSeconds == 0)
        let starts = audio.sentenceOffsets.map(\.startSeconds)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 })
        #expect((starts.last ?? 0) < audio.duration)
        let file = try AVAudioFile(forReading: folder.appendingPathComponent("p.caf"))
        #expect(file.fileFormat.sampleRate == 22_050)
    }

    @Test func shortSentencesSpokenTogetherAreTimedSeparately() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroGroup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraph = SentenceSplitter().split(DraftParagraph(text: "You’re smart. You’re rich. You have taste. "
            + "You’re important. Look at me."), startIndex: 0)
        let settings = RenderSettings(voiceIdentifier: "kokoro.af_heart")
        let url = folder.appendingPathComponent("p.caf")
        let audio = try await KokoroRenderer().render(paragraph, settings: settings, to: url)
        #expect(audio.sentenceOffsets.map(\.index) == [0, 1, 2, 3, 4])
        let starts = audio.sentenceOffsets.map(\.startSeconds)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 > 0.25 })
        #expect((starts.last ?? 0) < audio.duration - 0.3)
    }

    /// "}" alone made Kokoro throw "produced no phonemes" and lost the whole chapter. Between sentences of 40
    /// words it is its own call (`maxGroupWords`); between short ones it is left out of a group.
    @Test(arguments: [
        [KokoroRendererIntegrationTests.fortyWords, "}", KokoroRendererIntegrationTests.fortyWords],
        ["It was quiet.", "}", "Look at me."],
    ])
    func leavesOutASentenceWithNothingToSay(texts: [String]) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroSkip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraph = CleanedParagraph(text: texts.joined(separator: " "), sentences: texts.enumerated().map {
            Sentence(index: $0.offset, text: $0.element, chunks: [$0.element])
        })
        // The long case must reach Kokoro's single-sentence path.
        #expect(KokoroRenderer.speakItems(paragraph).map(\.sentenceIndexes)
                == (texts[0] == Self.fortyWords ? [[0], [1], [2]] : [[0, 1, 2]]))
        let settings = RenderSettings(voiceIdentifier: "kokoro.af_heart")
        let audio = try await KokoroRenderer().render(paragraph, settings: settings, to: folder.appendingPathComponent("p.caf"))
        #expect(audio.sentenceOffsets.map(\.index) == [0, 1, 2])
        let starts = audio.sentenceOffsets.map(\.startSeconds)
        // In a group, "}" shares the start of the sentence after it.
        #expect(starts[0] == 0 && starts[1] > 0 && starts[1] <= starts[2])
        #expect(starts[2] < audio.duration)
    }

    /// Each of these alone made Kokoro throw "produced no phonemes" ("½", "ª" and "5" never did).
    @Test(arguments: ["①", "❶", "ⓐ", "Ⅳ", "½", "ª", "5"])
    func rendersALoneCircledOrNumeralCharacter(text: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroPlain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 0)
        let settings = RenderSettings(voiceIdentifier: "kokoro.af_heart")
        let audio = try await KokoroRenderer().render(paragraph, settings: settings, to: folder.appendingPathComponent("p.caf"))
        #expect(audio.duration > 0.1)
    }

    @Test func cancellationStopsTheRender() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroCancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = Array(repeating: "This sentence is here to take a little time to speak.", count: 20).joined(separator: " ")
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 0)
        let settings = RenderSettings(voiceIdentifier: "kokoro.af_heart")
        let task = Task { try await KokoroRenderer().render(paragraph, settings: settings, to: folder.appendingPathComponent("p.caf")) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
