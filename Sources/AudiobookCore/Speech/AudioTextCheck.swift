import AVFAudio
import Foundation
import Speech

/// Finds words of a chapter that its finished audio does not say: transcribes the file on the Mac and compares the
/// transcript with the text. Runs only when the user asks for it. Nothing is downloaded or saved.
public enum AudioTextCheck {
    /// A run of words that is in the text but not in the audio, with a few words around it.
    public struct Passage: Sendable, Hashable {
        public var before: String
        public var missing: String
        public var after: String

        public init(before: String, missing: String, after: String) {
            self.before = before; self.missing = missing; self.after = after
        }
    }

    public enum CheckError: Error, LocalizedError, Sendable, Hashable {
        /// macOS has no speech model for this language (BCP 47 code) on this Mac.
        case noSpeechModel(language: String)
        case fileUnavailable(String)

        public var errorDescription: String? {
            switch self {
            case .noSpeechModel(let language):
                let name = Locale.current.localizedString(forIdentifier: language) ?? language
                return "macOS has no speech model for \(name) on this Mac, so the audio cannot be checked."
            case .fileUnavailable(let path): return "The audio file cannot be read: \(path)"
            }
        }
    }

    // MARK: - Comparing (pure)

    /// Fewer missing words in a row than this are taken for transcription noise.
    static let minimumMissingWords = 3
    /// Words shown on each side of a missing passage.
    static let contextWords = 6

    /// What the voice was given to say: the chapter title and the paragraphs, as `RenderQueue.speakList` lists
    /// them, shaped like the renderers do when `shapeText` is on.
    public static func expectedText(of chapter: CleanedChapter, fallbackTitle: String, shapeText: Bool) -> String {
        let hasTitle = !chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let title = CleanedParagraph(text: hasTitle ? chapter.title : fallbackTitle, sentences: [], isHeading: true)
        return ([title] + chapter.paragraphs)
            .map { shapeText ? SpeechTextShaper.shape($0).text : $0.text }
            .joined(separator: " ")
    }

    /// The passages of `expected` that `transcript` lacks, in reading order. A gap counts when at least
    /// `minimumMissingWords` more words are missing than the transcript has in their place: a misheard phrase is
    /// replaced by other words, a skipped one is not. Letters written as one word ("A, B, C, D" → "ABCD") are not
    /// missing.
    public static func missingPassages(expected: String, transcript: String) -> [Passage] {
        let words = words(in: expected)
        let keys = words.map(\.key), heard = self.words(in: transcript).map(\.key)
        func text(_ range: Range<Int>) -> String {
            guard let first = words[range].first, let last = words[range].last else { return "" }
            return String(expected[first.range.lowerBound..<last.range.upperBound])
        }
        return gaps(expected: keys, heard: heard).compactMap { missing, instead in
            guard missing.count - instead.count >= minimumMissingWords,
                  keys[missing].joined() != heard[instead].joined() else { return nil }
            return Passage(before: text(max(0, missing.lowerBound - contextWords)..<missing.lowerBound),
                           missing: text(missing),
                           after: text(missing.upperBound..<min(words.count, missing.upperBound + contextWords)))
        }
    }

    private struct Word {
        /// What is compared: lowercase, without accents and apostrophes.
        var key: String
        var range: Range<String.Index>
    }

    /// Words that a transcript often writes with digits or a sign ("fifty dollars" → "$50").
    private static let numberWords: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty",
        "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion",
        "trillion", "dollar", "dollars", "cent", "cents", "pound", "pounds", "pence", "euro", "euros", "percent",
    ]

    /// Splits at everything that is not a letter, number or apostrophe, so also at hyphens. Tokens with digits and
    /// `numberWords` are left out, as a number can be written either way.
    private static func words(in text: String) -> [Word] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" || $0 == "‘") }.compactMap { token in
            let key = token.filter { $0.isLetter || $0.isNumber }
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            guard !key.isEmpty, !key.contains(where: \.isNumber), !numberWords.contains(key) else { return nil }
            return Word(key: key, range: token.startIndex..<token.endIndex)
        }
    }

    /// Runs of expected words that were not heard, each with the other words heard in its place.
    private static func gaps(expected: [String], heard: [String]) -> [(missing: Range<Int>, instead: Range<Int>)] {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in heard.difference(from: expected) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var gaps: [(missing: Range<Int>, instead: Range<Int>)] = []
        var e = 0, h = 0
        while e < expected.count {
            let start = e, heardStart = h
            while removed.contains(e) { e += 1 }
            while inserted.contains(h) { h += 1 }
            if e > start { gaps.append((start..<e, heardStart..<h)) }
            // Past the word both have.
            e += 1
            h += 1
        }
        return gaps
    }

    // MARK: - Transcribing

    /// What is said in an audio file, with the speech model macOS has for `language` (BCP 47 code) or for another
    /// region of the same language. `onProgress` gets 0...1. Cancelling the task stops it.
    public static func transcribe(_ fileURL: URL, language: String,
                                  onProgress: @Sendable (Double) -> Void) async throws -> String {
        let installed = await SpeechTranscriber.installedLocales
        let wanted = Locale(identifier: language)
        guard let locale = installed.first(where: { $0.identifier(.bcp47) == wanted.identifier(.bcp47) })
                ?? installed.first(where: { $0.language.languageCode == wanted.language.languageCode }) else {
            throw CheckError.noSpeechModel(language: language)
        }
        guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
            throw CheckError.fileUnavailable(fileURL.path)
        }
        let file = try AVAudioFile(forReading: fileURL)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
            var transcript = ""
            for try await result in transcriber.results {
                transcript += String(result.text.characters) + " "
                if duration > 0 { onProgress(min(1, result.range.end.seconds / duration)) }
            }
            try Task.checkCancellation()
            return transcript
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
