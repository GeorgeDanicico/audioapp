import AVFAudio
import FluidAudio
import Foundation

/// Speaks paragraphs with a Kokoro voice into cached CAF files, one sentence at a time.
///
/// Rendering sentence by sentence (see `Spikes/KokoroSpike/RESULTS.md`) gives exact sentence start times
/// without word markers, and keeps each Kokoro call short. Each sentence's own leading and trailing silence is
/// cut and `sentenceGap` of silence goes between sentences. Kokoro speaks at 24 kHz; the audio is converted to
/// `settings.sampleRate`. `pitchMultiplier` does not apply to Kokoro voices.
public final class KokoroRenderer: ParagraphSynthesizing {
    /// Silence between two sentences of a paragraph, in seconds.
    public static let sentenceGap = 0.25
    /// |sample| at or below this counts as silence when trimming a sentence.
    static let silenceThreshold: Float = 0.004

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
            if !shaped.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { spoken = shaped }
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
        for item in Self.speakItems(spoken) {
            try Task.checkCancellation()
            let samples = try await synthesize(item, manager: manager, voice: pack, speed: speed)
            pieces.append(Piece(sentenceIndex: item.sentenceIndex, samples: samples))
        }
        try Task.checkCancellation()
        let joined = Self.join(pieces, sampleRate: KokoroAneConstants.sampleRate, gap: Self.sentenceGap)
        guard !joined.samples.isEmpty else { throw RenderError.speechFailed("The voice produced no audio.") }

        let duration = try Self.writeCache(joined.samples, sourceRate: Double(KokoroAneConstants.sampleRate),
                                           sampleRate: settings.sampleRate, to: fileURL)
        let offsets = joined.offsets.map {
            SentenceTiming(index: $0.index, startSeconds: min($0.startSeconds, duration))
        }
        return ParagraphAudio(duration: duration, sentenceOffsets: offsets, voiceIdentifier: info.identifier)
    }

    // MARK: - Speaking

    /// What one Kokoro call speaks: a sentence (with its chapter-wide index), or the whole paragraph when it
    /// has no sentences (the spoken chapter title).
    struct SpeakItem: Sendable, Hashable {
        var sentenceIndex: Int?
        var text: String
        /// Shorter pieces to fall back on when the whole text fails (`Sentence.chunks`).
        var chunks: [String]
    }

    static func speakItems(_ paragraph: CleanedParagraph) -> [SpeakItem] {
        guard !paragraph.sentences.isEmpty else {
            return [SpeakItem(sentenceIndex: nil, text: paragraph.text, chunks: [])]
        }
        return paragraph.sentences.map { SpeakItem(sentenceIndex: $0.index, text: $0.text, chunks: $0.chunks) }
    }

    /// One sentence's trimmed samples. A sentence Kokoro rejects is retried chunk by chunk.
    private func synthesize(_ item: SpeakItem, manager: KokoroAneManager, voice: String,
                            speed: Float) async throws -> [Float] {
        let text = Self.prepareText(item.text)
        guard !text.isEmpty else { return [] }
        do {
            return try await speak(text, manager: manager, voice: voice, speed: speed)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let chunks = item.chunks.map(Self.prepareText).filter { !$0.isEmpty }
            guard chunks.count > 1 else { throw RenderError.speechFailed(Self.message(error)) }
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
            return samples
        }
    }

    private func speak(_ text: String, manager: KokoroAneManager, voice: String, speed: Float) async throws -> [Float] {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: speed)
        return Self.trim(result.samples, sampleRate: result.sampleRate)
    }

    /// Fixes Kokoro reads wrongly: "St." before a name is spoken "stat", so it becomes "Saint"
    /// ("St. Ives", "St. Anne's"); "Main St." is left alone.
    static func prepareText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.replacingOccurrences(of: #"\bSt\.(?=\s+\p{Lu})"#, with: "Saint", options: .regularExpression)
    }

    // MARK: - Pure helpers (unit-tested)

    struct Piece: Sendable, Hashable {
        var sentenceIndex: Int?
        var samples: [Float]
    }

    /// Joins pieces with `gap` seconds of silence between non-empty ones. Each piece with a sentence index gets
    /// a start time where its audio begins (an empty piece starts where the next audio would).
    static func join(_ pieces: [Piece], sampleRate: Int, gap: Double) -> (samples: [Float], offsets: [SentenceTiming]) {
        let gapSamples = Int((gap * Double(sampleRate)).rounded())
        var samples: [Float] = []
        var offsets: [SentenceTiming] = []
        for piece in pieces {
            if !piece.samples.isEmpty, !samples.isEmpty { samples += [Float](repeating: 0, count: gapSamples) }
            if let index = piece.sentenceIndex {
                offsets.append(SentenceTiming(index: index, startSeconds: Double(samples.count) / Double(sampleRate)))
            }
            samples += piece.samples
        }
        return (samples, offsets)
    }

    /// Cuts leading and trailing near-silence, keeping 15 ms before and 40 ms after the sound so consonants
    /// are not clipped. All-silent input gives an empty array.
    static func trim(_ samples: [Float], sampleRate: Int) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > silenceThreshold }),
              let last = samples.lastIndex(where: { abs($0) > silenceThreshold }) else { return [] }
        let start = max(0, first - sampleRate * 15 / 1000)
        let end = min(samples.count, last + 1 + sampleRate * 40 / 1000)
        return Array(samples[start..<end])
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
