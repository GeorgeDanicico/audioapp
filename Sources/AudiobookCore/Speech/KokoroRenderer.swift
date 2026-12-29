import AVFAudio
import FluidAudio
import Foundation

/// Speaks paragraphs with a Kokoro voice into cached CAF files, mostly one sentence at a time.
///
/// Rendering sentence by sentence gives exact sentence start times
/// without word markers, and keeps each Kokoro call short. A very short sentence said alone ("Look at me.")
/// comes out flat and robotic, so short sentences are spoken together with their neighbors
/// (`groups(wordCounts:)`) and their start times are read from Kokoro's phoneme durations
/// (`sentenceStartFrames`), or else found at the pauses between them (`sentenceStarts`). Each sentence's own leading and trailing silence is
/// cut and `sentenceGap` of silence goes between sentences. Kokoro speaks at 24 kHz; the audio is converted to
/// `settings.sampleRate`. `pitchMultiplier` does not apply to Kokoro voices. Text with no letter or number that
/// has a sound (`String.isSpeakable`) is not given to Kokoro, which fails on it; its sentence still gets a start time.
/// Word times come from the same durations (`spokenWords`); a call whose words cannot be lined up gets none.
public final class KokoroRenderer: ParagraphSynthesizing {
    /// Silence between two sentences of a paragraph, in seconds.
    public static let sentenceGap = 0.25
    /// |sample| at or below this counts as silence when trimming a sentence.
    static let silenceThreshold: Float = 0.004
    /// How long after a word's sound begins its first phoneme starts in Kokoro's durations, in seconds.
    /// Measured on the real model: 30-80 ms, 54 ms on average.
    static let wordDelay = 0.05

    private let engine: KokoroEngine

    public init(engine: KokoroEngine = .shared) {
        self.engine = engine
    }

    public func render(_ paragraph: CleanedParagraph, settings: RenderSettings,
                       to fileURL: URL) async throws -> ParagraphAudio {
        try Task.checkCancellation()
        guard let info = VoiceCatalog.resolve(settings.voiceIdentifier), info.engine == .kokoro,
              let pack = KokoroVoices.packName(info.identifier) else { throw RenderError.noVoice }
        guard !paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RenderError.speechFailed("The paragraph has no text.")
        }
        var spoken = paragraph
        if settings.shapeText {
            let shaped = SpeechTextShaper.shape(paragraph)
            if shaped.text.isSpeakable { spoken = shaped }
        }

        let manager: KokoroAneManager
        do {
            manager = try await engine.prepare()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RenderError.speechFailed("The natural voices could not be loaded: \(Self.message(error))")
        }

        let speed = KokoroVoices.speed(forRate: settings.speechRate)
        var pieces: [Piece] = []
        for item in Self.speakItems(spoken, displayed: paragraph) {
            try Task.checkCancellation()
            pieces.append(try await synthesize(item, manager: manager, voice: pack, speed: speed,
                                               shapeText: settings.shapeText))
        }
        try Task.checkCancellation()
        let joined = Self.join(pieces, sampleRate: KokoroAneConstants.sampleRate, gap: Self.sentenceGap)
        guard !joined.samples.isEmpty else { throw RenderError.speechFailed("The voice produced no audio.") }

        let duration = try Self.writeCache(joined.samples, sourceRate: Double(KokoroAneConstants.sampleRate),
                                           sampleRate: settings.sampleRate, to: fileURL)
        let offsets = joined.offsets.map { offset in
            SentenceTiming(index: offset.index, startSeconds: min(offset.startSeconds, duration),
                           words: offset.words?.map {
                WordTiming(location: $0.location, length: $0.length, startSeconds: min($0.startSeconds, duration))
            })
        }
        return ParagraphAudio(duration: duration, sentenceOffsets: offsets, voiceIdentifier: info.identifier)
    }

    // MARK: - Speaking

    /// What one Kokoro call speaks: one or more sentences (with their chapter-wide indexes), or the whole
    /// paragraph when it has no sentences (the spoken chapter title).
    struct SpeakItem: Sendable, Hashable {
        struct Part: Sendable, Hashable {
            var sentenceIndex: Int?
            var text: String
            /// Shorter pieces to fall back on when the whole text fails (`Sentence.chunks`).
            var chunks: [String]
            /// The sentence as the reader shows it, which its word timings refer to; nil for the title.
            var displayed: String?
        }
        var parts: [Part]
        var sentenceIndexes: [Int] { parts.compactMap(\.sentenceIndex) }
    }

    /// A sentence of at most this many words is short: said alone, Kokoro reads it flat.
    static let shortSentenceWords = 4
    /// Most words spoken in one call made of several sentences.
    static let maxGroupWords = 40

    /// `displayed` is the paragraph before it was shaped, with the same sentences in the same order; nil when it
    /// was not shaped.
    static func speakItems(_ paragraph: CleanedParagraph, displayed: CleanedParagraph? = nil) -> [SpeakItem] {
        guard !paragraph.sentences.isEmpty else {
            return [SpeakItem(parts: [.init(sentenceIndex: nil, text: paragraph.text, chunks: [])])]
        }
        let parts = zip(paragraph.sentences, (displayed ?? paragraph).sentences).map {
            SpeakItem.Part(sentenceIndex: $0.index, text: $0.text, chunks: $0.chunks, displayed: $1.text)
        }
        return groups(wordCounts: parts.map { wordCount($0.text) }).map { SpeakItem(parts: Array(parts[$0])) }
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// Which consecutive sentences are spoken in one call. A run of short sentences is one group ("You're
    /// smart. You're rich. Look at me."); a short sentence alone between longer ones joins the sentence before
    /// it, or else the one after it. A group never passes `maxGroupWords` unless it is one sentence.
    static func groups(wordCounts: [Int]) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        func words(_ r: Range<Int>) -> Int { wordCounts[r].reduce(0, +) }
        func isShort(_ i: Int) -> Bool { wordCounts[i] <= shortSentenceWords }
        // Runs of short sentences, and long sentences alone.
        for i in wordCounts.indices {
            if let last = groups.last, isShort(i), isShort(last.upperBound - 1),
               words(last) + wordCounts[i] <= maxGroupWords {
                groups[groups.count - 1] = last.lowerBound..<(i + 1)
            } else {
                groups.append(i..<(i + 1))
            }
        }
        // A short sentence alone joins a neighbor.
        var g = 0
        while g < groups.count {
            let r = groups[g]
            guard groups.count > 1, r.count == 1, isShort(r.lowerBound) else { g += 1; continue }
            if g > 0, words(groups[g - 1]) + words(r) <= maxGroupWords {
                groups[g - 1] = groups[g - 1].lowerBound..<r.upperBound
                groups.remove(at: g)
            } else if g + 1 < groups.count, words(groups[g + 1]) + words(r) <= maxGroupWords {
                groups[g + 1] = r.lowerBound..<groups[g + 1].upperBound
                groups.remove(at: g)
            } else {
                g += 1
            }
        }
        return groups
    }

    /// The trimmed samples of one item, with its sentence and word times. Several sentences are spoken in one call
    /// and split at their pauses; if that call fails, each sentence is spoken on its own. Sentences with nothing
    /// speakable are left out of the call.
    private func synthesize(_ item: SpeakItem, manager: KokoroAneManager, voice: String,
                            speed: Float, shapeText: Bool) async throws -> Piece {
        guard item.parts.count > 1 else {
            return try await synthesize(item.parts[0], manager: manager, voice: voice, speed: speed, shapeText: shapeText)
        }
        let allTexts = item.parts.map { Self.prepareText($0.text) }
        let texts = allTexts.filter(\.isSpeakable)
        guard !texts.isEmpty else { return Piece(sentences: item.sentenceIndexes, starts: [], samples: []) }
        do {
            let result = try await manager.synthesizeDetailed(text: texts.joined(separator: " "), voice: voice,
                                                              speed: speed)
            guard let range = Self.trimRange(result.samples, sampleRate: result.sampleRate) else {
                return Piece(sentences: item.sentenceIndexes, starts: [], samples: [])
            }
            let samples = Array(result.samples[range])
            var starts: [Int]
            if result.acousticFrames > 0, result.samples.count % result.acousticFrames == 0,
               let frames = Self.sentenceStartFrames(phonemes: result.phonemes, durations: result.predictedDurations,
                                                     sentences: texts.count) {
                let perFrame = result.samples.count / result.acousticFrames
                let lead = result.sampleRate * 15 / 1000
                starts = [0] + frames.map { $0 * perFrame - lead - range.lowerBound }
            } else {
                starts = Self.sentenceStarts(samples, sampleRate: result.sampleRate,
                                             weights: texts.map { max(1, $0.filter(\.isLetter).count) })
            }
            for k in starts.indices.dropFirst() {
                starts[k] = min(max(starts[k], starts[k - 1] + 1), max(0, samples.count - 1))
            }
            starts = Self.startsForAll(starts, speakable: allTexts.map(\.isSpeakable), end: samples.count)
            let words = await wordTimings(item.parts, result: result, trimmed: range, manager: manager,
                                          shapeText: shapeText)
            return Piece(sentences: item.sentenceIndexes, starts: starts, samples: samples, words: words)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            var pieces: [Piece] = []
            for part in item.parts {
                try Task.checkCancellation()
                pieces.append(try await synthesize(part, manager: manager, voice: voice, speed: speed,
                                                   shapeText: shapeText))
            }
            let joined = Self.join(pieces, sampleRate: KokoroAneConstants.sampleRate, gap: Self.sentenceGap)
            let starts = joined.offsets.map { Int(($0.startSeconds * Double(KokoroAneConstants.sampleRate)).rounded()) }
            return Piece(sentences: joined.offsets.map(\.index), starts: starts, samples: joined.samples,
                         words: joined.offsets.map(\.words))
        }
    }

    /// One sentence's trimmed samples, none when it has nothing speakable. A sentence Kokoro rejects is retried
    /// chunk by chunk, without word times.
    private func synthesize(_ item: SpeakItem.Part, manager: KokoroAneManager, voice: String,
                            speed: Float, shapeText: Bool) async throws -> Piece {
        let text = Self.prepareText(item.text)
        guard text.isSpeakable else { return Piece(sentenceIndex: item.sentenceIndex, samples: []) }
        do {
            let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: speed)
            guard let range = Self.trimRange(result.samples, sampleRate: result.sampleRate) else {
                return Piece(sentenceIndex: item.sentenceIndex, samples: [])
            }
            let words = await wordTimings([item], result: result, trimmed: range, manager: manager, shapeText: shapeText)
            return Piece(sentenceIndex: item.sentenceIndex, samples: Array(result.samples[range]), words: words)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let chunks = item.chunks.map(Self.prepareText).filter(\.isSpeakable)
            guard item.chunks.count > 1, !chunks.isEmpty else { throw RenderError.speechFailed(Self.message(error)) }
            var samples: [Float] = []
            for (i, chunk) in chunks.enumerated() {
                try Task.checkCancellation()
                if i > 0 { samples += [Float](repeating: 0, count: KokoroAneConstants.sampleRate / 10) }
                do {
                    samples += try await speak(chunk, manager: manager, voice: voice, speed: speed)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw RenderError.speechFailed(Self.message(error))
                }
            }
            return Piece(sentenceIndex: item.sentenceIndex, samples: samples)
        }
    }

    /// The word times of each sentence of one call, in seconds from the start of `trimmed`. Empty when Kokoro's
    /// durations and words do not line up.
    private func wordTimings(_ parts: [SpeakItem.Part], result: KokoroAneSynthesisResult, trimmed: Range<Int>,
                             manager: KokoroAneManager, shapeText: Bool) async -> [[WordTiming]] {
        let displayed = parts.compactMap(\.displayed)
        guard displayed.count == parts.count, let text = result.normalizedText,
              result.acousticFrames > 0, result.samples.count % result.acousticFrames == 0,
              let spoken = await Self.spokenWords(
                inputIds: result.inputIds, durations: result.predictedDurations, phonemes: result.phonemes,
                normalizedText: text, samplesPerFrame: result.samples.count / result.acousticFrames,
                trimmed: trimmed, sampleRate: result.sampleRate,
                groupCount: { word in
                    // A failed lookup counts as no group, so the total does not match and no time is saved.
                    ((try? await manager.englishPhonemes(for: word)) ?? "").split(whereSeparator: \.isWhitespace)
                        .count { $0.contains(where: \.isLetter) }
                }) else { return [] }
        return WordAligner.align(sentences: displayed, spoken: spoken) { token in
            let text = Self.prepareText(shapeText ? SpeechTextShaper.shape(token) : token)
            return NemoTextNormalizer.normalize(text, language: .english).split(whereSeparator: \.isWhitespace)
                .map(String.init)
        }
    }

    private func speak(_ text: String, manager: KokoroAneManager, voice: String, speed: Float) async throws -> [Float] {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: speed)
        return Self.trim(result.samples, sampleRate: result.sampleRate)
    }

    /// Fixes Kokoro reads wrongly: "St." before a name is spoken "stat", so it becomes "Saint"
    /// ("St. Ives", "St. Anne's"); "Main St." is left alone. Accented and non-Latin letters, which Kokoro drops,
    /// become plain Latin ones ("Dvořák" → "Dvorak", "λόγος" → "logos"). Micro units are spelled out first
    /// ("5 μm" → "5 micrometers"): as a letter, "μ" would become "m" and name another unit. Circled, Roman
    /// numeral, full-width and other compatibility letters and digits become plain ones ("①" → "1", "Ⅳ" → "IV").
    static func prepareText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let saint = trimmed.replacingOccurrences(of: #"\bSt\.(?=\s+\p{Lu})"#, with: "Saint", options: .regularExpression)
        return plainLetters(plainCompatibility(spellMicroUnits(saint)))
    }

    private static let microUnits: [String: String] = [
        "m": "micrometers", "g": "micrograms", "s": "microseconds", "l": "microliters", "L": "microliters",
        "A": "microamps", "V": "microvolts", "W": "microwatts", "F": "microfarads", "mol": "micromoles",
    ]

    /// The micro sign or Greek mu before one of `microUnits`, on its own or after a number.
    private static func spellMicroUnits(_ text: String) -> String {
        var s = text
        for (unit, name) in microUnits {
            s = s.replacingOccurrences(of: #"(?<=\d)(?=[µμ]\#(unit)(?!\p{L}))"#, with: " ", options: .regularExpression)
            s = s.replacingOccurrences(of: #"(?<!\p{L})[µμ]\#(unit)(?!\p{L})"#, with: name, options: .regularExpression)
        }
        return s
    }

    /// Replaces letters and numbers Kokoro has no sound for, or misreads, with plain ones. Fractions ("½"), "ª",
    /// "º", superscripts and modifier letters stay as they are. An enclosed one is set apart from the letters and
    /// digits it touches, so "①②" is not read as "12".
    private static func plainCompatibility(_ text: String) -> String {
        func plainForm(_ character: Character) -> String {
            let same = String(character)
            guard !character.isASCII, character.isLetter || character.isNumber, !character.isRaisedOrModifier,
                  character != "ª", character != "º" else { return same }
            let plain = same.precomposedStringWithCompatibilityMapping
            if plain != same {
                // A fraction maps to digits around "⁄", which would read "½" as "12".
                return plain.contains("\u{2044}") ? same : plain
            }
            // Numbers with no mapping, such as "❶".
            if !character.isLetter, let value = character.wholeNumberValue { return String(value) }
            return same
        }
        /// Circled, parenthesized and other enclosed characters.
        func isEnclosed(_ character: Character) -> Bool {
            switch character.unicodeScalars.first?.value ?? 0 {
            case 0x2460...0x24FF, 0x2776...0x2793, 0x3200...0x32FF, 0x1F100...0x1F1FF: true
            default: false
            }
        }
        func isLetterOrNumber(_ character: Character?) -> Bool {
            character.map { $0.isLetter || $0.isNumber } ?? false
        }
        let characters = Array(text)
        var out = ""
        for (i, character) in characters.enumerated() {
            let plain = plainForm(character)
            guard isEnclosed(character), plain != String(character) else {
                out += plain
                continue
            }
            let next = i + 1 < characters.count ? characters[i + 1] : nil
            if isLetterOrNumber(i > 0 ? characters[i - 1] : nil) { out += " " }
            out += plain
            // An enclosed neighbor brings its own space.
            if isLetterOrNumber(next), !(next.map(isEnclosed) ?? false) { out += " " }
        }
        return out
    }

    /// Latin letters that do not decompose into a plain letter and a diacritic.
    private static let plainForms: [Character: String] = [
        "ø": "o", "Ø": "O", "ł": "l", "Ł": "L", "đ": "d", "Đ": "D", "ß": "ss", "ẞ": "SS", "æ": "ae", "Æ": "AE",
        "œ": "oe", "Œ": "OE",
    ]

    /// Rewrites each run of letters; punctuation, quotes and everything else stay as they are.
    private static func plainLetters(_ text: String) -> String {
        var out = "", word = ""
        func endWord() {
            if !word.allSatisfy(\.isASCII) {
                let latin = word.applyingTransform(.toLatin, reverse: false) ?? word
                let bare = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
                word = bare.map { plainForms[$0] ?? String($0) }.joined()
            }
            out += word
            word = ""
        }
        for character in text {
            if character.isLetter {
                word.append(character)
            } else {
                endWord()
                out.append(character)
            }
        }
        endWord()
        return out
    }

    // MARK: - Pure helpers (unit-tested)

    /// The audio of one Kokoro call: its sentences and where each starts in `samples`, in samples. `words` has each
    /// sentence's word times, in seconds from the start of `samples`; nil, or no entry, when they are not known.
    struct Piece: Sendable, Hashable {
        var sentences: [Int]
        var starts: [Int]
        var samples: [Float]
        var words: [[WordTiming]?]

        init(sentences: [Int], starts: [Int], samples: [Float], words: [[WordTiming]?] = []) {
            self.sentences = sentences
            self.starts = starts
            self.samples = samples
            self.words = words
        }

        /// One sentence (or the title, with no index) starting at the beginning.
        init(sentenceIndex: Int?, samples: [Float], words: [[WordTiming]?] = []) {
            self.init(sentences: sentenceIndex.map { [$0] } ?? [], starts: [0], samples: samples, words: words)
        }
    }

    /// Joins pieces with `gap` seconds of silence between non-empty ones. Each sentence gets a start time where
    /// its audio begins (a sentence of an empty piece starts where the next audio would). Its words move with it and
    /// never start before it: `wordDelay` is longer than the margin kept before a sentence.
    static func join(_ pieces: [Piece], sampleRate: Int, gap: Double) -> (samples: [Float], offsets: [SentenceTiming]) {
        let gapSamples = Int((gap * Double(sampleRate)).rounded())
        var samples: [Float] = []
        var offsets: [SentenceTiming] = []
        for piece in pieces {
            if !piece.samples.isEmpty, !samples.isEmpty { samples += [Float](repeating: 0, count: gapSamples) }
            for (i, index) in piece.sentences.enumerated() {
                let start = piece.samples.isEmpty ? 0 : min(i < piece.starts.count ? piece.starts[i] : 0,
                                                            piece.samples.count)
                let startSeconds = Double(samples.count + start) / Double(sampleRate)
                let shift = Double(samples.count) / Double(sampleRate)
                let words = i < piece.words.count ? piece.words[i] : nil
                offsets.append(SentenceTiming(index: index, startSeconds: startSeconds, words: words?.map {
                    WordTiming(location: $0.location, length: $0.length,
                               startSeconds: max(startSeconds, shift + $0.startSeconds))
                }))
            }
            samples += piece.samples
        }
        return (samples, offsets)
    }

    /// The start of every sentence of a call, from the starts of its spoken ones. A sentence left out starts
    /// where the next spoken one does, or at `end`.
    static func startsForAll(_ spoken: [Int], speakable: [Bool], end: Int) -> [Int] {
        var next = 0
        return speakable.map { isSpoken in
            let start = next < spoken.count ? spoken[next] : end
            if isSpoken { next += 1 }
            return start
        }
    }

    /// A pause at least this long can be the gap between two sentences spoken in one call.
    static let sentencePause = 0.12

    /// Where each of several sentences spoken in one call starts, in samples; the first starts at 0. `weights`
    /// (one per sentence, such as its letter count) give where each sentence should start if speech were even;
    /// the boundary is the end of the pause nearest that point, less the 15 ms `trim` keeps before speech,
    /// or the point itself when there is no pause left. Starts always increase.
    static func sentenceStarts(_ samples: [Float], sampleRate: Int, weights: [Int]) -> [Int] {
        guard weights.count > 1, !samples.isEmpty else { return [Int](repeating: 0, count: max(1, weights.count)) }
        let window = max(1, sampleRate / 100)
        let windows = (samples.count + window - 1) / window
        let silent = (0..<windows).map { w in
            samples[(w * window)..<min(samples.count, (w + 1) * window)].allSatisfy { abs($0) <= silenceThreshold }
        }
        // Pauses as [first, last] window ranges, long enough to sit between sentences.
        var pauses: [ClosedRange<Int>] = []
        var w = 0
        while w < windows {
            guard silent[w] else { w += 1; continue }
            let start = w
            while w < windows, silent[w] { w += 1 }
            if Double((w - start) * window) / Double(sampleRate) >= sentencePause { pauses.append(start...(w - 1)) }
        }
        let total = Double(weights.reduce(0, +))
        let lead = sampleRate * 15 / 1000
        var starts = [0]
        var cumulative = 0.0
        var nextPause = 0
        for k in 1..<weights.count {
            cumulative += Double(weights[k - 1])
            let expected = Double(samples.count) * cumulative / max(1, total)
            let previous = starts[k - 1]
            // The nearest unused pause after the previous start, keeping one for each later boundary if possible.
            let remainingBoundaries = weights.count - 1 - k
            let candidates = pauses.indices.filter { $0 >= nextPause && $0 < pauses.count - remainingBoundaries }
            var start: Int
            if let best = candidates.min(by: {
                abs(Double(pauses[$0].lowerBound + pauses[$0].upperBound + 1) * Double(window) / 2 - expected)
                    < abs(Double(pauses[$1].lowerBound + pauses[$1].upperBound + 1) * Double(window) / 2 - expected)
            }) {
                start = (pauses[best].upperBound + 1) * window - lead
                nextPause = best + 1
            } else {
                start = Int(expected)
            }
            start = min(max(start, previous + 1), samples.count - 1)
            starts.append(start)
        }
        return starts
    }

    /// Cuts leading and trailing near-silence, keeping 15 ms before and 40 ms after the sound so consonants
    /// are not clipped. All-silent input gives an empty array.
    static func trim(_ samples: [Float], sampleRate: Int) -> [Float] {
        trimRange(samples, sampleRate: sampleRate).map { Array(samples[$0]) } ?? []
    }

    /// The part of `samples` that `trim` keeps; nil when all of it is silent.
    static func trimRange(_ samples: [Float], sampleRate: Int) -> Range<Int>? {
        guard let first = samples.firstIndex(where: { abs($0) > silenceThreshold }),
              let last = samples.lastIndex(where: { abs($0) > silenceThreshold }) else { return nil }
        let start = max(0, first - sampleRate * 15 / 1000)
        let end = min(samples.count, last + 1 + sampleRate * 40 / 1000)
        return start..<end
    }

    /// Where sentences 2...n of one Kokoro call start, in acoustic frames from Kokoro's own durations.
    /// `durations` has one count per token: BOS, each scalar of `phonemes`, EOS. A sentence ends at `.`, `!`,
    /// `?` or `…`, with any closing quotes or brackets, before a space; the next sentence starts at the first
    /// token after that space. Nil when the tokens do not line up with `phonemes` (Kokoro split the text into
    /// several passes, or dropped a symbol) or the ends found are not exactly `sentences - 1`.
    static func sentenceStartFrames(phonemes: String, durations: [Int32], sentences: Int) -> [Int]? {
        let scalars = Array(phonemes.unicodeScalars)
        guard sentences > 1, durations.count == scalars.count + 2 else { return nil }
        let enders: Set<Unicode.Scalar> = [".", "!", "?", "…"]
        let closers: Set<Unicode.Scalar> = ["”", "’", "\"", "'", ")", "]", "»"]
        var tokenStarts: [Int] = []
        var i = 0
        while i < scalars.count {
            guard enders.contains(scalars[i]) else { i += 1; continue }
            var j = i + 1
            while j < scalars.count, enders.contains(scalars[j]) || closers.contains(scalars[j]) { j += 1 }
            guard j < scalars.count, scalars[j].properties.isWhitespace else { i = j; continue }
            while j < scalars.count, scalars[j].properties.isWhitespace { j += 1 }
            if j < scalars.count { tokenStarts.append(j + 1) }  // + 1 for BOS
            i = j
        }
        guard tokenStarts.count == sentences - 1 else { return nil }
        var frames: [Int] = []
        var sum = 0, token = 0
        for start in tokenStarts {
            while token < start { sum += Int(durations[token]); token += 1 }
            frames.append(sum)
        }
        return frames
    }

    /// The words of one Kokoro call and when each starts, in seconds from the start of `trimmed`, the part of its
    /// samples that is kept. `durations` has the frames of each of `inputIds`: 0 begins and ends a pass, 16 is the
    /// space, and what lies between them is one group of `phonemes`. Most words are one group; for one that may be
    /// several ("US", "state-of-the-art") `groupCount` tells how many. It is not asked about plain words: alone,
    /// "ip" is spelled out, but in a sentence it is not. Nil when the ids, `phonemes` and words do not line up.
    static func spokenWords(inputIds: [Int32], durations: [Int32], phonemes: String, normalizedText: String,
                            samplesPerFrame: Int, trimmed: Range<Int>, sampleRate: Int,
                            groupCount: (String) async -> Int) async -> [WordAligner.SpokenWord]? {
        guard inputIds.count == durations.count else { return nil }
        var groupFrames: [Int] = []
        var frame = 0, inGroup = false
        for (id, duration) in zip(inputIds, durations) {
            let isSound = id != 0 && id != 16
            if isSound, !inGroup { groupFrames.append(frame) }
            inGroup = isSound
            frame += Int(duration)
        }
        let groups = phonemes.split(whereSeparator: \.isWhitespace)
        guard groups.count == groupFrames.count else { return nil }
        // An opening quote can be a group of its own.
        let voiced = zip(groups, groupFrames).filter { $0.0.contains(where: \.isLetter) }.map(\.1)
        let words = normalizedText.split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { $0.contains { $0.isLetter || $0.isNumber } }

        func spoken(_ word: String, group: Int) -> WordAligner.SpokenWord {
            let start = voiced[group] * samplesPerFrame - Int(wordDelay * Double(sampleRate)) - trimmed.lowerBound
            return .init(text: word, startSeconds: Double(min(max(start, 0), trimmed.count)) / Double(sampleRate))
        }
        if words.count == voiced.count { return words.indices.map { spoken(words[$0], group: $0) } }
        var result: [WordAligner.SpokenWord] = []
        var group = 0
        for word in words {
            let count = isPlainWord(word) ? 1 : await groupCount(word)
            guard group + count <= voiced.count else { return nil }
            if count > 0 { result.append(spoken(word, group: group)) }
            group += count
        }
        return group == voiced.count ? result : nil
    }

    /// Only letters and apostrophes inside any outer punctuation, and no initialism.
    private static func isPlainWord(_ word: String) -> Bool {
        let core = word.trimmingCharacters(in: .alphanumerics.inverted)
        return core.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" } && core.filter(\.isUppercase).count <= 1
    }

    /// Writes mono samples as the cache CAF (16-bit PCM at `sampleRate`, converted from `sourceRate`), through
    /// a temporary file so a failure never leaves a partial file. Returns the duration written, in seconds.
    static func writeCache(_ samples: [Float], sourceRate: Double, sampleRate: Double, to fileURL: URL) throws -> Double {
        guard sampleRate > 0,
              let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1,
                                         interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                                         interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw RenderError.encodingFailed("Unsupported sample rate \(sampleRate).")
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }

        let output: AVAudioPCMBuffer
        if sourceRate == sampleRate {
            output = input
        } else {
            output = try convert(input, to: target)
        }

        let fm = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        let tempURL = folder.appendingPathComponent(
            ".\(fileURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).tmp.caf")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                let file = try AVAudioFile(forWriting: tempURL, settings: SpeechRenderer.cacheFileSettings(sampleRate: sampleRate),
                                           commonFormat: .pcmFormatFloat32, interleaved: false)
                try file.write(from: output)
            }  // the file closes here
            if fm.fileExists(atPath: fileURL.path) {
                _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: fileURL)
            }
        } catch {
            try? fm.removeItem(at: tempURL)
            throw RenderError.encodingFailed(error.localizedDescription)
        }
        return Double(output.frameLength) / sampleRate
    }

    private static func convert(_ input: AVAudioPCMBuffer, to target: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let converter = AVAudioConverter(from: input.format, to: target) else {
            throw RenderError.encodingFailed("Cannot convert \(Int(input.format.sampleRate)) Hz audio.")
        }
        let capacity = AVAudioFrameCount((Double(input.frameLength) * target.sampleRate / input.format.sampleRate).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw RenderError.encodingFailed("Out of memory converting audio.")
        }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let source = input
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if given {
                inputStatus.pointee = .endOfStream
                return nil
            }
            given = true
            inputStatus.pointee = .haveData
            return source
        }
        if status == .error { throw RenderError.encodingFailed(error?.localizedDescription ?? "Conversion failed.") }
        return output
    }

    private static func message(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
