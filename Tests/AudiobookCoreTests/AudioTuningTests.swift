import AVFAudio
import Foundation
import Testing
@testable import AudiobookCore

@Suite("SpeechTextShaper")
struct SpeechTextShaperTests {
    @Test func spellsOutAbbreviations() {
        #expect(SpeechTextShaper.shape("Mr. Hale met Dr. Wren on St. Mark's Day.")
                == "Mister Hale met Doctor Wren on Saint Mark's Day.")
        #expect(SpeechTextShaper.shape("Bring tools, e.g. a hammer, etc., and see p. 12 or pp. 4–9.")
                == "Bring tools, for example, a hammer, et cetera, and see page 12 or pages 4 to 9.")
        #expect(SpeechTextShaper.shape("Apples, pears, etc.") == "Apples, pears, et cetera.")
    }

    @Test func dashesBecomePausesAndRangesReadTo() {
        #expect(SpeechTextShaper.shape("He came—late, as usual — and left.") == "He came, late, as usual, and left.")
        #expect(SpeechTextShaper.shape("The war of 1914–1918 ended.") == "The war of 1914 to 1918 ended.")
        #expect(SpeechTextShaper.shape("Dated 2023-05-01.") == "Dated 2023-05-01.")
    }

    @Test func dropsCitationMarksAndFixesEllipses() {
        #expect(SpeechTextShaper.shape("As shown before.[12] Next [3, 4] point¹.") == "As shown before. Next point.")
        #expect(SpeechTextShaper.shape("Well... maybe") == "Well… maybe")
    }

    @Test func romanNumeralsInHeadings() {
        #expect(SpeechTextShaper.shape("CHAPTER IV", isHeading: true) == "Chapter 4.")
        #expect(SpeechTextShaper.shape("Book XII: The Return", isHeading: true) == "Book 12: The Return.")
        #expect(SpeechTextShaper.shape("IX.", isHeading: true) == "9.")
        #expect(SpeechTextShaper.shape("Part I", isHeading: true) == "Part 1.")
        // Not a canonical numeral, or not after a keyword: left alone.
        #expect(SpeechTextShaper.shape("Chapter IIII") == "Chapter IIII")
        #expect(SpeechTextShaper.shape("I said so.") == "I said so.")
        // The pronoun after a keyword word stays "I".
        #expect(SpeechTextShaper.shape("The letter I wrote after my son was born said, hi.")
                == "The letter I wrote after my son was born said, hi.")
        #expect(SpeechTextShaper.shape("It was the best book I'd read.") == "It was the best book I'd read.")
        #expect(SpeechTextShaper.shape("the part I liked") == "the part I liked")
        #expect(SpeechTextShaper.shape("Chapter I describes it.") == "Chapter 1 describes it.")
        #expect(SpeechTextShaper.shape("See chapter I for details.") == "See chapter 1 for details.")
        #expect(SpeechTextShaper.shape("Letter I.", isHeading: true) == "Letter 1.")
        #expect(SpeechTextShaper.romanValue("XLIV") == 44)
        #expect(SpeechTextShaper.romanValue("IC") == nil)
    }

    @Test func allCapsBecomesTitleCaseButAcronymsInProseStay() {
        #expect(SpeechTextShaper.shape("THE RETURN OF THE KING", isHeading: true) == "The Return of the King.")
        #expect(SpeechTextShaper.shape("She worked at NASA for years.") == "She worked at NASA for years.")
    }

    @Test func headingKeepsItsOwnFinalPunctuation() {
        #expect(SpeechTextShaper.shape("Where Now?", isHeading: true) == "Where Now?")
    }

    @Test func shapedSentencesCanStillBeFoundInTheShapedParagraph() {
        let text = "Mr. Hale arrived in 1851 — late. His letters (pp. 41–44) say more.[3] Dr. Wren disagreed."
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 5)
        let shaped = SpeechTextShaper.shape(paragraph)
        #expect(shaped.sentences.map(\.index) == paragraph.sentences.map(\.index))
        for sentence in shaped.sentences {
            let needle = sentence.text.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(shaped.text.contains(needle), "\(needle) not in \(shaped.text)")
        }
    }

    @Test(arguments: [
        ("−5 degrees", "minus 5 degrees"),
        ("It fell to −5.", "It fell to minus 5."),
        ("10−4 is six.", "10 minus 4 is six."),
        ("The − sign.", "The − sign."),
        ("A 3 × 4 grid, 5×6.", "A 3 times 4 grid, 5 times 6."),
        ("The × marks it.", "The × marks it."),
        // Powers.
        ("5² and 2³.", "5 squared and 2 cubed."),
        ("5 m², 3 cm³, 2 km², 9 ft², 4 mi², 6mm² and E = mc².",
         "5 m squared, 3 cm cubed, 2 km squared, 9 ft squared, 4 mi squared, 6mm squared and E = mc squared."),
        ("10⁶ or 10¹² or 10²³.", "10 to the power of 6 or 10 to the power of 12 or 10 to the power of 23."),
        ("The point¹ of the sum² and the room⁶.", "The point of the sum and the room."),
        ("10⁻⁶ metres, 10⁻² more.", "10 to the power of minus 6 metres, 10 to the power of minus 2 more."),
        ("1024², 1499², 2100³, 11984² and 3.1984².",
         "1024 squared, 1499 squared, 2100 cubed, 11984 squared and 3.1984 squared."),
        // After a year a superscript is a footnote mark.
        ("In 1984² and 1929¹², not 1500³ or 2099⁶.", "In 1984 and 1929, not 1500 or 2099."),
        ("From 1914–1918³ on (1945).² Later.", "From 1914 to 1918 on (1945). Later."),
        // Subscripts.
        ("H₂O and C₆H₁₂O₆.", "H 2 O and C 6 H 12 O 6."),
        ("Take x₁.", "Take x 1."),
        ("CO₂ and CO2 levels.", "C O 2 and C O 2 levels."),
        ("The CO20 model and CO alone.", "The CO20 model and CO alone."),
        // Ranges in brackets keep their numbers.
        ("A value in [0, 1].", "A value in 0, 1."),
        ("Scaled to [-1] or [0–9] or [5, 0].", "Scaled to [-1] or 0 to 9 or 5, 0."),
        ("The range is [1, 10].", "The range is 1, 10."),
        ("The interval [2, 3], a number between [4, 5], values in [6, 7].",
         "The interval 2, 3, a number between 4, 5, values in 6, 7."),
        ("The range [1, 2] and they are [3, 4] with a value in [5, 6].",
         "The range 1, 2 and they are 3, 4 with a value in 5, 6."),
        // Citations are still dropped.
        ("As shown in [3, 4].", "As shown in."),
        ("This is [12]. It grew[10] fast [20, 30].", "This is. It grew fast."),
        ("The analysis [1, 2] holds.", "The analysis holds."),
        // Regnal numbers.
        ("Louis XIV and Henry VIII met.", "Louis the 14th and Henry the 8th met."),
        ("Elizabeth II, Pius XII, John Paul II and Benedict XVI.",
         "Elizabeth the 2nd, Pius the 12th, John Paul the 2nd and Benedict the 16th."),
        ("Napoleon III's court.", "Napoleon the 3rd's court."),
        ("The reign of Henry I. It ended.", "The reign of Henry the 1st. It ended."),
        ("Henry I’s heir was George V.", "Henry the 1st’s heir was George the 5th."),
        ("Then with Henry I went home.", "Then with Henry I went home."),
        ("Tell George I’m here.", "Tell George I’m here."),
        ("World War II and Malcolm X.", "World War II and Malcolm X."),
        ("Henry IIII and Louis XL.", "Henry IIII and Louis XL."),
        // A middle initial is not a regnal number.
        ("George V. Higgins wrote it.", "George V Higgins wrote it."),
        ("William I. Thomas and James V. Forrestal met John V. Lindsay.",
         "William I Thomas and James V Forrestal met John V Lindsay."),
        ("Richard X. Smith and George V. A. Higgins.", "Richard X Smith and George V A Higgins."),
        ("He saw George V. The king left.", "He saw George the 5th. The king left."),
        ("After Henry VIII. Nobody came.", "After Henry the 8th. Nobody came."),
        // AT&T.
        ("AT&T and R&D.", "A T and T and R and D."),
    ])
    func symbolsAreSpelledOutForTheEar(_ input: String, _ expected: String) {
        #expect(SpeechTextShaper.shape(input) == expected)
    }

    @Test(arguments: [
        ("SRP: THE SINGLE RESPONSIBILITY PRINCIPLE", "SRP: The Single Responsibility Principle."),
        ("THE TCP/IP STACK AND I/O", "The TCP/IP Stack and I/O."),
        ("TRUE AND/OR FALSE", "True And/or False."),
        ("WHY MY GYM", "Why My Gym."),
        ("LOUIS XIV OF FRANCE", "Louis the 14th of France."),
        ("THE AT&T STORY", "The A T and T Story."),
        ("MR. AND MRS. SMITH VS. DR. JONES", "Mr. and Mrs. Smith Vs. Dr. Jones."),
        ("MR SMITH OF SMITH LTD", "Mr Smith of Smith Ltd."),
        ("ST. JOHN THE BAPTIST", "St. John the Baptist."),
        ("LT. DAN AND SGT. PEPPER ON SUNSET BLVD.", "Lt. Dan and Sgt. Pepper on Sunset Blvd."),
    ])
    func acronymsStayUppercaseInTitleCase(_ input: String, _ expected: String) {
        #expect(SpeechTextShaper.shape(input, isHeading: true) == expected)
    }

    @Test func shapedSymbolSentencesCanStillBeFoundInTheShapedParagraph() {
        let text = "Louis XIV paid AT&T −5 dollars. The range is [1, 10] in m². Water is H₂O, not CO₂."
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 0)
        let shaped = SpeechTextShaper.shape(paragraph)
        #expect(shaped.sentences.count == 3)
        for sentence in shaped.sentences {
            #expect(shaped.text.contains(sentence.text), "\(sentence.text) not in \(shaped.text)")
        }
    }

    @Test func middleInitialsLoseTheirPeriod() {
        #expect(SpeechTextShaper.shape("“Jesse L. Livermore, the operator, is missing,” it said.")
                == "“Jesse L Livermore, the operator, is missing,” it said.")
        #expect(SpeechTextShaper.shape("J. P. Morgan lent it.") == "J P Morgan lent it.")
        // Not a lone initial, or the next word is not capitalized: left alone.
        #expect(SpeechTextShaper.shape("The U.S. Army came.") == "The U.S. Army came.")
        #expect(SpeechTextShaper.shape("Plan B. then failed.") == "Plan B. then failed.")
    }

    @Test func openingSingleQuoteBecomesAnApostrophe() {
        #expect(SpeechTextShaper.shape("Having an ‘edge’ and surviving.") == "Having an 'edge’ and surviving.")
        // Apostrophes inside words are not touched.
        #expect(SpeechTextShaper.shape("We’re told ‘no’.") == "We’re told 'no’.")
    }

    @Test func readAndLivesAreRespelledAsTheVerb() {
        #expect(SpeechTextShaper.shape("I had read it. Read it now.") == "I had red it. Read it now.")
        #expect(SpeechTextShaper.shape("It was READ aloud.") == "It was red aloud.")
        #expect(SpeechTextShaper.shape("She lives here; their lives changed.") == "She livs here; their lives changed.")
        #expect(SpeechTextShaper.shape("I will read it.") == "I will read it.")
    }

    @Test func moneyWithAThousandMillionOrBillionSuffix() {
        // The Psychology of Money, "7. Freedom" at 4:49: "$20k" was said "dollar twenty k".
        #expect(SpeechTextShaper.shape("paying $20k per year") == "paying 20 thousand dollars per year")
        #expect(SpeechTextShaper.shape("paying $20 k per year") == "paying 20 thousand dollars per year")
        #expect(SpeechTextShaper.shape("$1.5M then $3B, $2bn and $40K.")
                == "1.5 million dollars then 3 billion dollars, 2 billion dollars and 40 thousand dollars.")
        #expect(SpeechTextShaper.shape("£50k or €2m.") == "50 thousand pounds or 2 million euros.")
        // Not money, or no suffix: left for the engine.
        #expect(SpeechTextShaper.shape("A 401k plan and $5 M&A fees cost $1,000.")
                == "A 401k plan and $5 M and A fees cost $1,000.")
        #expect(SpeechTextShaper.shape("It cost $20 knowing that.") == "It cost $20 knowing that.")
    }

    @Test(arguments: [
        ("paying 20k$ per year", "paying 20 thousand dollars per year"),
        ("paying 20 K$ per year", "paying 20 thousand dollars per year"),
        ("It cost 20k$.", "It cost 20 thousand dollars."),
        ("1.5M€, 2bn£ and 3mn$.", "1.5 million euros, 2 billion pounds and 3 million dollars."),
        ("20$, 1,000€ and 5£.", "20 dollars, 1,000 euros and 5 pounds."),
        ("1$, 1€ or 1£, not 11$ or 0.1$.", "1 dollar, 1 euro or 1 pound, not 11 dollars or 0.1 dollars."),
        // The sign belongs to the number after it, or comes first as before.
        ("5 $20", "5 $20"),
        ("5$20", "5$20"),
        ("$20k", "20 thousand dollars"),
        ("$5 M&A", "$5 M and A"),
    ])
    func moneyWithTheSignLast(_ text: String, _ expected: String) {
        #expect(SpeechTextShaper.shape(text) == expected)
    }

    @Test(arguments: [
        // The verb.
        ("Same with those who live in big homes.", "Same with those who liv in big homes."),
        ("people who look rich who live at the razor’s edge", "people who look rich who liv at the razor’s edge"),
        ("You only live once. Live within your means.", "You only liv once. Liv within your means."),
        ("We want to live well, and they live there.", "We want to liv well, and they liv there."),
        ("Long live the king!", "Long liv the king!"),
        ("He lives here. Jane lives in Ohio. The family that lives next door.",
         "He livs here. Jane livs in Ohio. The family that livs next door."),
        ("THOSE WHO LIVE", "Those Who Liv"),
        ("than this which he now lives, nor lives any other", "than this which he now livs, nor livs any other"),
        ("She still lives here.", "She still livs here."),
        // The adjective and the noun.
        ("We are live right now.", "We are live right now."),
        ("We’re live from Paris and it's live on air.", "We’re live from Paris and it's live on air."),
        ("The show went live. It was streamed live.", "The show went live. It was streamed live."),
        ("Live music and a live audience; see it live.", "Live music and a live audience; see it live."),
        ("A live-action film.", "A live-action film."),
        ("Their lives changed. Many lives in danger. Saving lives in Africa.",
         "Their lives changed. Many lives in danger. Saving lives in Africa."),
        ("How the other half lives.", "How the other half lives."),
        ("Neither homes nor lives were lost.", "Neither homes nor lives were lost."),
        ("The only lives that matter.", "The only lives that matter."),
        ("people who live austere lives with less", "people who liv austere lives with less"),
        ("He lived well. Alive. Livestock. Delivery.", "He lived well. Alive. Livestock. Delivery."),
    ])
    func liveIsTheVerbUnlessANeighborSaysOtherwise(_ input: String, _ expected: String) {
        #expect(SpeechTextShaper.shape(input) == expected)
    }

    @Test func chapterTitleNumberIsNotASentenceOfItsOwn() {
        let title = CleanedParagraph(text: "6. Tails, You Win", sentences: [], isHeading: true)
        #expect(SpeechTextShaper.shape(title).text == "Chapter 6: Tails, You Win.")
        #expect(SpeechTextShaper.shape("6. Tails, You Win", isHeading: true, isTitle: true)
            == "Chapter 6: Tails, You Win.")
        #expect(SpeechTextShaper.shape("6", isHeading: true, isTitle: true) == "Chapter 6.")
        #expect(SpeechTextShaper.shape("IV.", isHeading: true, isTitle: true) == "Chapter 4.")
        #expect(SpeechTextShaper.shape("Chapter 6. Tails", isHeading: true, isTitle: true) == "Chapter 6: Tails.")
        #expect(SpeechTextShaper.shape("Part I: The Start", isHeading: true, isTitle: true) == "Part 1: The Start.")
        #expect(SpeechTextShaper.shape("12. MAN IN THE CAR", isHeading: true, isTitle: true)
            == "Chapter 12: Man in the Car.")
        // A heading inside a chapter keeps its number, without the full stop.
        #expect(SpeechTextShaper.shape("2. Low rates", isHeading: true) == "2: Low rates.")
        // Not a numbered heading.
        #expect(SpeechTextShaper.shape("7 Habits of Success", isHeading: true, isTitle: true) == "7 Habits of Success.")
        #expect(SpeechTextShaper.shape("C. Glossary", isHeading: true, isTitle: true) == "C Glossary.")
        #expect(SpeechTextShaper.shape("1984", isHeading: true, isTitle: true) == "1984.")
        // Prose is untouched.
        #expect(SpeechTextShaper.shape("6. Tails, You Win") == "6. Tails, You Win")
    }

    @Test func headingSentencesAreShapedAsTheHeading() {
        let heading = SentenceSplitter().split(DraftParagraph(text: "3. Never Enough", isHeading: true), startIndex: 0)
        let shaped = SpeechTextShaper.shape(heading)
        #expect(shaped.text == "3: Never Enough.")
        #expect(shaped.sentences.map(\.text) == ["3: Never Enough."])
    }

    @Test func sentencesAndChunksAreShapedAlike() {
        let text = "Nassim Taleb put it this way: “Having an ‘edge’ and surviving are two different things.” "
            + "Jesse L. Livermore had read the tape."
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 0)
        let shaped = SpeechTextShaper.shape(paragraph)
        #expect(shaped.sentences.count == 2)
        for sentence in shaped.sentences {
            #expect(shaped.text.contains(sentence.text), "\(sentence.text) not in \(shaped.text)")
            #expect(!sentence.chunks.joined(separator: " ").contains("‘"))
        }
        #expect(shaped.sentences.last?.text == "Jesse L Livermore had red the tape.")
    }
}

@Suite("RenderSettings decoding")
struct RenderSettingsDecodingTests {
    @Test func settingsSavedBeforeTuningDecodeToNeutralValues() throws {
        let legacy = #"{"speechRate":0.45,"headingPause":0.8,"paragraphPause":0.4,"sampleRate":22050,"bitRate":64000}"#
        let decoded = try JSONDecoder().decode(RenderSettings.self, from: Data(legacy.utf8))
        #expect(decoded == RenderSettings(speechRate: 0.45))
    }

    @Test func roundTripsEveryField() throws {
        let settings = RenderSettings(voiceIdentifier: "v", speechRate: 0.47, headingPause: 1.2, paragraphPause: 0.5,
                                      sampleRate: 24000, bitRate: 96000, pitchMultiplier: 0.96, shapeText: true,
                                      trimSilence: true, leadInSilence: 0.6, tailSilence: 1.5,
                                      normalizeLoudness: true, targetLoudness: -19, peakCeiling: -2)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(RenderSettings.self, from: data) == settings)
    }
}

@Suite("Silence and loudness")
struct SilenceAndLoudnessTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tune-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// 16-bit CAF: `before` s of silence, `seconds` s of sine at `amplitude`, `after` s of silence.
    private func caf(_ name: String, before: Double = 0, seconds: Double, after: Double = 0,
                     amplitude: Double = 0.3, rate: Double = 22050) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let file = try AVAudioFile(forWriting: url, settings: SpeechRenderer.cacheFileSettings(sampleRate: rate),
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let lead = Int(before * rate), body = Int(seconds * rate), tail = Int(after * rate)
        let frames = AVAudioFrameCount(lead + body + tail)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let p = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) {
            p[i] = (lead..<(lead + body)).contains(i) ? Float(amplitude * sin(2 * .pi * 440 * Double(i) / rate)) : 0
        }
        try file.write(from: buffer)
        file.close()
        return url
    }

    @Test func trimsOuterSilenceAndKeepsMargins() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try caf("p.caf", before: 0.5, seconds: 1.0, after: 0.7)
        let result = try #require(try SilenceTrimmer.trim(fileAt: url))
        #expect(abs(result.leadingSeconds - (0.5 - SilenceTrimmer.keepBefore)) < 0.005)
        #expect(abs(result.duration - (1.0 + SilenceTrimmer.keepBefore + SilenceTrimmer.keepAfter)) < 0.005)
        let file = try AVAudioFile(forReading: url)
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - result.duration) < 0.001)
        #expect(file.fileFormat.streamDescription.pointee.mBitsPerChannel == 16)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["p.caf"])
    }

    @Test func silentFileIsLeftAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try caf("s.caf", before: 1, seconds: 0)
        #expect(try SilenceTrimmer.trim(fileAt: url) == nil)
    }

    @Test func loudnessGainReachesTargetOrStopsAtCeiling() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // Sine at 0.3: RMS ≈ -13.5 dBFS, peak ≈ -10.5 dBFS. Target -20 → about -6.5 dB.
        let loud = try caf("loud.caf", before: 0.5, seconds: 1, amplitude: 0.3)
        let gain = try AudioEncoder.loudnessGain(parts: [AssemblyPart(fileURL: loud, silenceBefore: 0)],
                                                 target: -20, ceiling: -3)
        #expect(abs(20 * log10(Double(gain)) - (-6.5)) < 0.3)
        // Sine at 0.5: RMS ≈ -9 dBFS, peak ≈ -6 dBFS. Target -5 wants +4 dB but the -3 dB ceiling allows +3.
        let hot = try caf("hot.caf", seconds: 1, amplitude: 0.5)
        let capped = try AudioEncoder.loudnessGain(parts: [AssemblyPart(fileURL: hot, silenceBefore: 0)],
                                                   target: -5, ceiling: -3)
        #expect(abs(20 * log10(Double(capped)) - 3) < 0.3)
        // Very quiet: the change is limited to +12 dB.
        let quiet = try caf("quiet.caf", seconds: 1, amplitude: 0.01)
        let limited = try AudioEncoder.loudnessGain(parts: [AssemblyPart(fileURL: quiet, silenceBefore: 0)],
                                                    target: -20, ceiling: -3)
        #expect(abs(20 * log10(Double(limited)) - AudioEncoder.maxGainChange) < 0.01)
    }

    @Test func bitRateIsMovedToOneTheEncoderAccepts() {
        // Mono AAC at 24 kHz and below tops out at 64 kbps; 44.1 kHz allows more.
        #expect(AudioEncoder.supportedBitRate(96000, sampleRate: 24000) == 64000)
        #expect(AudioEncoder.supportedBitRate(128000, sampleRate: 22050) == 64000)
        #expect(AudioEncoder.supportedBitRate(64000, sampleRate: 24000) == 64000)
        #expect(AudioEncoder.supportedBitRate(96000, sampleRate: 44100) == 96000)
    }

    /// Every sample-rate and bit-rate pair the settings can hold writes a chapter (24 kHz + 96 kbps used to fail
    /// with '!dat').
    @Test(arguments: [22050.0, 24000, 44100], [48000, 64000, 96000, 128000])
    func everySettingsComboEncodes(sampleRate: Double, bitRate: Int) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let part = try caf("a.caf", seconds: 0.5, rate: 22050)
        let out = folder.appendingPathComponent("out.m4a")
        let settings = RenderSettings(sampleRate: sampleRate, bitRate: bitRate, pitchMultiplier: 0.95,
                                      trimSilence: true, normalizeLoudness: true)
        let result = try await AudioEncoder().assemble(
            parts: [AssemblyPart(fileURL: part, silenceBefore: 0)],
            metadata: ChapterAudioMetadata(title: "T", bookTitle: "B", author: nil, trackNumber: 1, trackCount: 1),
            settings: settings, to: out)
        #expect(abs(result.duration - 0.5) < 0.01)
        #expect(try AVAudioFile(forReading: out).fileFormat.sampleRate == sampleRate)
    }

    @Test func assemblyAddsTailSilenceAndNormalizes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let part = try caf("a.caf", seconds: 1, amplitude: 0.3)
        let out = folder.appendingPathComponent("out.m4a")
        let settings = RenderSettings(tailSilence: 1.5, normalizeLoudness: true, targetLoudness: -20)
        let result = try await AudioEncoder().assemble(
            parts: [AssemblyPart(fileURL: part, silenceBefore: 0.5)],
            metadata: ChapterAudioMetadata(title: "T", bookTitle: "B", author: nil, trackNumber: 1, trackCount: 1),
            settings: settings, to: out)
        #expect(abs(result.duration - 3.0) < 0.01)
        #expect(abs(result.partStartSeconds[0] - 0.5) < 0.01)

        // Decoded level of the tone part is near the target.
        let file = try AVAudioFile(forReading: out)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let p = try #require(buffer.floatChannelData?[0])
        let rate = file.processingFormat.sampleRate
        let tone = (Int(0.7 * rate))..<(Int(1.3 * rate))
        let meanSquare = tone.reduce(0.0) { $0 + Double(p[$1] * p[$1]) } / Double(tone.count)
        #expect(abs(10 * log10(meanSquare) - (-20)) < 1)
    }
}

/// Real speech with the tuning on.
@MainActor
@Suite(.serialized, .enabled(if: VoiceCatalog.bestDefault() != nil))
struct TunedSpeechTests {
    @Test func trimmedShapedParagraphIsShorterAndKeepsTimings() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tuned-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "Mr. Hale arrived in 1851 — late, as usual. His letters (pp. 41–44) say more.[3] Dr. Wren disagreed."
        let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: 0)
        let renderer = SpeechRenderer()
        let plain = try await renderer.render(paragraph, settings: RenderSettings(),
                                              to: folder.appendingPathComponent("plain.caf"))
        let tuned = try await renderer.render(paragraph, settings: RenderSettings(pitchMultiplier: 0.96,
                                                                                 shapeText: true, trimSilence: true),
                                              to: folder.appendingPathComponent("tuned.caf"))
        let file = try AVAudioFile(forReading: folder.appendingPathComponent("tuned.caf"))
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - tuned.duration) < 0.01)
        #expect(tuned.sentenceOffsets.map(\.index) == paragraph.sentences.map(\.index))
        #expect(tuned.sentenceOffsets[0].startSeconds < 0.1)
        for (a, b) in zip(tuned.sentenceOffsets, tuned.sentenceOffsets.dropFirst()) {
            #expect(a.startSeconds < b.startSeconds)
        }
        #expect(tuned.sentenceOffsets.allSatisfy { $0.startSeconds <= tuned.duration })
        print("Tuned speech: plain \(plain.duration) s, tuned \(tuned.duration) s, offsets "
              + "\(tuned.sentenceOffsets.map { String(format: "%.2f", $0.startSeconds) })")
    }
}
