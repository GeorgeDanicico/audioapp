import AVFAudio
import Foundation

/// Speaks paragraphs with `AVSpeechSynthesizer.write` into cached CAF files and times each sentence and, from the
/// voice's word markers, each displayed word.
/// One instance owns one long-lived synthesizer; calls are serialized (one paragraph at a time).
///
/// Ported from the Phase 0 speech spike (`Spikes/SpeechSpike/RESULTS.md`). The traps it handles:
/// - a zero-length buffer ends an internal chunk, not the utterance; completion is the delegate's `didFinish`;
/// - marker `byteSampleOffset` is in bytes and restarts at 0 after every zero-length buffer;
/// - buffers arrive in the voice's own format (Eloquence: 16 kHz) and are converted to `settings.sampleRate`;
/// - a stopped utterance may still deliver buffers; they go to its own collector and are dropped;
/// - markers travel through Swift's shared medium-priority thread pool and buffers do not. When other work fills
///   the pool, markers arrive after the audio they belong to, and those not there by `didFinish` never arrive.
@MainActor
public final class SpeechRenderer: ParagraphSynthesizing {
    private let synthesizer = AVSpeechSynthesizer()
    private let delegate = SynthesizerDelegate()
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Replaces the watchdog limit (tests only).
    var watchdogOverride: Double?

    public init() {
        synthesizer.delegate = delegate
    }

    public func render(_ paragraph: CleanedParagraph, settings: RenderSettings,
                       to fileURL: URL) async throws -> ParagraphAudio {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await renderNow(paragraph, settings: settings, to: fileURL)
    }

    // MARK: - Serialization

    private func acquire() async {
        guard isBusy else { isBusy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Hands the turn to the next waiter (which then owns it) or frees it.
    private func release() {
        if waiters.isEmpty { isBusy = false } else { waiters.removeFirst().resume() }
    }

    // MARK: - Rendering

    private func renderNow(_ paragraph: CleanedParagraph, settings: RenderSettings,
                           to fileURL: URL) async throws -> ParagraphAudio {
        guard !paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RenderError.speechFailed("The paragraph has no text.")
        }
        // What is actually spoken. Sentence timing below uses the same shaped sentences, so it still lines up.
        var spoken = paragraph
        if settings.shapeText {
            let shaped = SpeechTextShaper.shape(paragraph)
            if !shaped.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { spoken = shaped }
        }
        let text = spoken.text
        guard let info = VoiceCatalog.resolve(settings.voiceIdentifier),
              let voice = AVSpeechSynthesisVoice(identifier: info.identifier) else { throw RenderError.noVoice }
        guard settings.sampleRate > 0,
              let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: settings.sampleRate,
                                               channels: 1, interleaved: false) else {
            throw RenderError.encodingFailed("Unsupported sample rate \(settings.sampleRate).")
        }

        let fm = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        var tempURL = folder.appendingPathComponent(
            ".\(fileURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).tmp.caf")
        var placed = false
        defer { if !placed { try? fm.removeItem(at: tempURL) } }
        var result = try await speak(text, voice: voice, settings: settings, outputFormat: outputFormat, to: tempURL)
        // Markers were lost: speak again once the pool has a free thread. The audio is already good, so a failure here
        // is not an error; what is still missing is estimated or left out below. The better attempt is kept whole,
        // audio and markers, as some voices speak a little longer or shorter each time.
        for attempt in 0..<Self.markerRetries where Self.lacksLastMarker(text: text, wordMarkers: result.wordMarkers) {
            await Self.waitForMarkerPool()
            try Task.checkCancellation()
            var retryURL = tempURL.deletingPathExtension().appendingPathExtension("\(attempt).caf")
            defer { try? fm.removeItem(at: retryURL) }
            let again = try? await speak(text, voice: voice, settings: settings, outputFormat: outputFormat, to: retryURL)
            try Task.checkCancellation()
            guard let again else { break }
            if again.wordMarkers.count > result.wordMarkers.count {
                result = again
                swap(&tempURL, &retryURL)
            }
        }

        var duration = Double(result.framesWritten) / settings.sampleRate
        var offsets = Self.sentenceOffsets(text: text, sentences: spoken.sentences,
                                           wordMarkers: result.wordMarkers, duration: duration)
        // Words are located in the displayed sentences, which match the spoken ones one for one.
        if let words = Self.wordTimings(text: text, sentences: paragraph.sentences,
                                        wordMarkers: result.wordMarkers, shapeText: settings.shapeText) {
            for i in offsets.indices { offsets[i].words = words[i] }
        }
        var leadingSeconds = 0.0
        do {
            if settings.trimSilence, let trim = try SilenceTrimmer.trim(fileAt: tempURL) {
                duration = trim.duration
                leadingSeconds = trim.leadingSeconds
            }
        } catch let error as RenderError {
            throw error
        } catch {
            throw RenderError.encodingFailed(error.localizedDescription)
        }
        offsets = Self.shifted(offsets, by: leadingSeconds, duration: duration)
        do {
            if fm.fileExists(atPath: fileURL.path) {
                _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: fileURL)
            }
            placed = true
        } catch {
            throw RenderError.encodingFailed(error.localizedDescription)
        }
        return ParagraphAudio(duration: duration, sentenceOffsets: offsets, voiceIdentifier: info.identifier)
    }

    /// Speaks `text` once into a new file at `fileURL`.
    private func speak(_ text: String, voice: AVSpeechSynthesisVoice, settings: RenderSettings,
                       outputFormat: AVAudioFormat, to fileURL: URL) async throws -> UtteranceCollector.Result {
        let file: AVAudioFile
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            file = try AVAudioFile(forWriting: fileURL, settings: Self.cacheFileSettings(sampleRate: settings.sampleRate),
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw RenderError.encodingFailed(error.localizedDescription)
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = settings.speechRate
        utterance.pitchMultiplier = min(max(settings.pitchMultiplier, 0.5), 2)
        let collector = UtteranceCollector(file: file, outputFormat: outputFormat)
        let (onBuffer, onMarkers) = UtteranceCollector.callbacks(for: collector)
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        let timeout = watchdogOverride ?? max(30, 0.5 * Double(words))

        let watchdog = Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { collector.finish(.timedOut) }
        }
        let synthesizer = self.synthesizer, delegate = self.delegate
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard collector.wait(continuation) else { return } // already cancelled
                delegate.expect(utterance, collector)
                synthesizer.write(utterance, toBufferCallback: onBuffer, toMarkerCallback: onMarkers)
            }
        } onCancel: {
            collector.finish(.cancelled)
        }
        watchdog.cancel()
        delegate.forget(utterance)
        let result = collector.close()

        switch result.outcome {
        case .finished: break
        case .cancelled:
            synthesizer.stopSpeaking(at: .immediate)
            throw CancellationError()
        case .timedOut:
            synthesizer.stopSpeaking(at: .immediate)
            throw RenderError.speechTimedOut(seconds: timeout)
        case .synthesizerCancelled:
            throw RenderError.speechFailed("The speech synthesizer cancelled the paragraph.")
        }
        if let error = result.error { throw RenderError.encodingFailed(error.localizedDescription) }
        guard result.framesWritten > 0 else { throw RenderError.speechFailed("The voice produced no audio.") }
        return result
    }

    /// CAF file format: linear PCM, 16-bit signed integer, mono, little-endian, interleaved.
    nonisolated static func cacheFileSettings(sampleRate: Double) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }

    // MARK: - Word markers

    /// How often a paragraph is spoken again, at most, for lost markers. While the pool stays busy, about half of the
    /// attempts lose some again.
    private nonisolated static let markerRetries = 10

    /// Returns when the thread pool that carries the markers has run the work queued before this call (or when the
    /// task is cancelled). Awaiting the detached task itself would raise its priority and move it to another pool.
    private nonisolated static func waitForMarkerPool() async {
        let turn = AsyncStream<Void> { continuation in
            Task.detached(priority: .medium) { continuation.finish() }
        }
        for await _ in turn {}
    }

    /// True when no marker reaches into the last word of `text` that has a letter or digit. Markers are lost from some
    /// point to the end, and English voices usually mark that word, alone or in a phrase, so this means that some were lost.
    /// Eloquence voices send no marker for a last word in a non-Latin script with no punctuation after it.
    nonisolated static func lacksLastMarker(text: String, wordMarkers: [WordMark]) -> Bool {
        guard let last = text.split(whereSeparator: \.isWhitespace)
            .last(where: { $0.contains { $0.isLetter || $0.isNumber } }) else { return false }
        let start = last.startIndex.utf16Offset(in: text), end = text.utf16.count
        return !wordMarkers.contains { (0..<end).contains($0.location) && $0.length > start - $0.location }
    }

    /// A `.word` marker as it arrived.
    struct ArrivedMark: Sendable, Hashable {
        var location: Int
        var length: Int
        /// Frames from the start of the marker's internal chunk.
        var frame: Int
        /// Frames received before the chunk that was arriving with the marker: its own chunk, unless it is late.
        var chunkStart: Int
    }

    /// The markers, in order of arrival, in seconds from the start of the audio, which is `frames` long. The time of
    /// one that came after its own chunk is unknown. Those that came after all the audio are left out; when the times
    /// go back, a late one is among the others, and none is kept. The text ranges say nothing here: some voices
    /// repeat them or go back.
    nonisolated static func wordMarks(_ arrived: [ArrivedMark], frames: Int, sampleRate: Double) -> [WordMark] {
        let marks = arrived.filter { $0.chunkStart < frames }
        let starts = marks.map { $0.chunkStart + $0.frame }
        if zip(starts, starts.dropFirst()).contains(where: >) { return [] }
        return zip(marks, starts).map { mark, start in
            WordMark(location: mark.location, length: mark.length, seconds: Double(start) / sampleRate)
        }
    }

    // MARK: - Sentence timing

    /// The text a `.word` marker covers (UTF-16 range in the paragraph text) and when it is spoken.
    struct WordMark: Sendable, Hashable {
        var location: Int
        var length = 0
        var seconds: Double
    }

    /// One start time per sentence: each sentence is located in `text` in order (searching on from the previous
    /// match, estimated by character position when not found) and timed by the first word marker that starts
    /// inside it; sentences without one are interpolated between their neighbours. Monotonic, within
    /// `0...duration`.
    nonisolated static func sentenceOffsets(text: String, sentences: [Sentence], wordMarkers: [WordMark],
                                            duration: Double) -> [SentenceTiming] {
        guard !sentences.isEmpty else { return [] }
        let starts = sentenceStarts(text: text, sentences: sentences)
        let length = (text as NSString).length

        var times: [Double?] = starts.indices.map { i in
            let lower = starts[i], upper = i + 1 < starts.count ? starts[i + 1] : Int.max
            return wordMarkers.first { $0.location >= lower && $0.location < upper }?.seconds
        }
        // Interpolate gaps by character position, anchored at (0, 0) and (length, duration).
        for i in times.indices where times[i] == nil {
            let previous = (0..<i).last { times[$0] != nil }
            let next = (i + 1..<times.count).first { times[$0] != nil }
            let (p0, t0) = previous.map { (starts[$0], times[$0] ?? 0) } ?? (0, 0)
            let (p1, t1) = next.map { (starts[$0], times[$0] ?? duration) } ?? (max(length, starts[i]), duration)
            let fraction = p1 > p0 ? Double(starts[i] - p0) / Double(p1 - p0) : 0
            times[i] = t0 + (t1 - t0) * min(max(fraction, 0), 1)
        }
        var result: [SentenceTiming] = []
        var last = 0.0
        for (sentence, time) in zip(sentences, times) {
            let clamped = min(max(time ?? last, last, 0), max(duration, 0))
            last = clamped
            result.append(SentenceTiming(index: sentence.index, startSeconds: clamped))
        }
        return result
    }

    /// The word times of each of `sentences` (the displayed ones) from the markers of the spoken `text`, before
    /// any trimming. A marker outside the text is ignored; nil when no marker is left. Some voices mark each part
    /// of "in-the-know" or "R&D": only the first marker of a space-separated word counts, for the whole word, so
    /// that a part is not taken for a word elsewhere in the text. Others mark a phrase at once: its first word gets
    /// the time, and the rest get none.
    nonisolated static func wordTimings(text: String, sentences: [Sentence], wordMarkers: [WordMark],
                                        shapeText: Bool) -> [[WordTiming]]? {
        let end = text.utf16.count
        let tokens = text.split(whereSeparator: \.isWhitespace)
        let starts = tokens.map { $0.startIndex.utf16Offset(in: text) }
        var times = [Double?](repeating: nil, count: tokens.count)
        var next = 0 // the first word that a marker can still time: they are taken in text order
        for mark in wordMarkers where mark.location >= 0 && mark.length > 0 && mark.location <= end - mark.length {
            guard let i = starts.lastIndex(where: { $0 <= mark.location }), i >= next else { continue }
            times[i] = mark.seconds
            next = i + 1
        }
        guard next > 0 else { return nil }
        // Words without a marker are aligned too, or a "the" with one could be paired with another "the". So the
        // aligner gets the number of each spoken word as its time.
        let spoken = tokens.enumerated().map { WordAligner.SpokenWord(text: String($1), startSeconds: Double($0)) }
        let aligned = WordAligner.align(sentences: sentences.map(\.text), spoken: spoken) { token in
            (shapeText ? SpeechTextShaper.shape(token) : token).split(whereSeparator: \.isWhitespace).map(String.init)
        }
        return aligned.map { words in
            words.compactMap { word in
                guard let time = times[Int(word.startSeconds)] else { return nil }
                return WordTiming(location: word.location, length: word.length, startSeconds: time)
            }
        }
    }

    /// The timings after `leadingSeconds` of silence were cut from the start: sentences stay within
    /// `0...duration`, and a word never starts before its own sentence.
    nonisolated static func shifted(_ timings: [SentenceTiming], by leadingSeconds: Double,
                                    duration: Double) -> [SentenceTiming] {
        timings.map { timing in
            let start = min(max(timing.startSeconds - leadingSeconds, 0), duration)
            let words = timing.words?.map { word in
                var word = word
                word.startSeconds = min(max(word.startSeconds - leadingSeconds, start), duration)
                return word
            }
            return SentenceTiming(index: timing.index, startSeconds: start, words: words)
        }
    }

    /// UTF-16 start of each sentence in `text`, non-decreasing.
    nonisolated static func sentenceStarts(text: String, sentences: [Sentence]) -> [Int] {
        let ns = text as NSString
        let length = ns.length
        let totalSentenceLength = max(1, sentences.reduce(0) { $0 + ($1.text as NSString).length })
        var starts: [Int] = []
        var searchFrom = 0
        var lengthBefore = 0
        for sentence in sentences {
            let needle = sentence.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let previousStart = starts.last ?? 0
            var found: NSRange?
            if !needle.isEmpty, searchFrom <= length {
                let range = ns.range(of: needle, options: [], range: NSRange(location: searchFrom, length: length - searchFrom))
                if range.location != NSNotFound { found = range }
            }
            if let found {
                starts.append(found.location)
                searchFrom = NSMaxRange(found)
            } else {
                let estimate = Int((Double(lengthBefore) / Double(totalSentenceLength) * Double(length)).rounded())
                let start = min(max(estimate, previousStart, searchFrom), length)
                starts.append(start)
                searchFrom = min(max(searchFrom, start + 1), length)
            }
            lengthBefore += (sentence.text as NSString).length
        }
        return starts
    }
}

// MARK: - Per-utterance state (touched from the synthesizer's callbacks)

/// How an utterance ended.
private enum UtteranceOutcome: Sendable {
    case finished, timedOut, cancelled, synthesizerCancelled
}

/// Collects one utterance's audio into its CAF file and its word markers. Lock-protected: the synthesizer calls
/// back on the main thread today, but nothing here depends on that.
private final class UtteranceCollector: @unchecked Sendable {
    struct Result {
        var outcome: UtteranceOutcome
        var framesWritten: AVAudioFramePosition
        var wordMarkers: [SpeechRenderer.WordMark]
        var error: Error?
    }

    private let lock = NSLock()
    private let file: AVAudioFile
    private let outputFormat: AVAudioFormat
    private var continuation: CheckedContinuation<Void, Never>?
    private var outcome: UtteranceOutcome?
    private var converter: ParagraphConverter?
    private var sourceFormat: AVAudioFormat?
    private var sourceFrames: AVAudioFramePosition = 0
    /// Source frames received before the latest zero-length buffer (start of the current internal chunk).
    private var chunkBaseFrames: AVAudioFramePosition = 0
    private var framesWritten: AVAudioFramePosition = 0
    private var wordMarkers: [SpeechRenderer.ArrivedMark] = []
    private var error: Error?

    init(file: AVAudioFile, outputFormat: AVAudioFormat) {
        self.file = file
        self.outputFormat = outputFormat
    }

    /// Stores the continuation to resume on finish. Returns false (and resumes at once) when already finished.
    func wait(_ c: CheckedContinuation<Void, Never>) -> Bool {
        lock.lock()
        if outcome != nil { lock.unlock(); c.resume(); return false }
        continuation = c
        lock.unlock()
        return true
    }

    /// The first call wins. A normal finish flushes the converter so no resampler tail is lost.
    func finish(_ how: UtteranceOutcome) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        if how == .finished, let converter {
            do { try converter.convert(nil, endOfStream: true) { try write($0) } } catch { record(error) }
        }
        outcome = how
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume()
    }

    /// Closes the file; call once, after the utterance finished. Later callbacks are ignored.
    func close() -> Result {
        lock.lock(); defer { lock.unlock() }
        file.close()
        let marks = SpeechRenderer.wordMarks(wordMarkers, frames: Int(sourceFrames),
                                             sampleRate: sourceFormat?.sampleRate ?? outputFormat.sampleRate)
        return Result(outcome: outcome ?? .cancelled, framesWritten: framesWritten, wordMarkers: marks, error: error)
    }

    func handle(buffer: AVAudioBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard outcome == nil, let pcm = buffer as? AVAudioPCMBuffer else { return } // late buffers are dropped
        if pcm.frameLength == 0 {
            chunkBaseFrames = sourceFrames // end of an internal chunk, not of the utterance
            return
        }
        sourceFrames += AVAudioFramePosition(pcm.frameLength)
        if converter == nil {
            sourceFormat = pcm.format
            converter = ParagraphConverter(source: pcm.format, destination: outputFormat)
        }
        do {
            try converter?.convert(pcm, endOfStream: false) { try write($0) }
        } catch {
            record(error)
        }
    }

    func handle(markers: [AVSpeechSynthesisMarker]) {
        lock.lock(); defer { lock.unlock() }
        guard outcome == nil else { return }
        let bytesPerFrame = Int(sourceFormat?.streamDescription.pointee.mBytesPerFrame ?? 4)
        for marker in markers where marker.mark == .word {
            wordMarkers.append(.init(location: marker.textRange.location, length: marker.textRange.length,
                                     frame: marker.byteSampleOffset / max(bytesPerFrame, 1),
                                     chunkStart: Int(chunkBaseFrames)))
        }
    }

    /// Called with the lock held.
    private func write(_ buffer: AVAudioPCMBuffer) throws {
        guard buffer.frameLength > 0 else { return }
        try file.write(from: buffer)
        framesWritten += AVAudioFramePosition(buffer.frameLength)
    }

    private func record(_ e: Error) { if error == nil { error = e } }

    /// Built in a nonisolated context so the closures are not inferred `@MainActor` (Swift 6 would add a runtime
    /// isolation check that traps if AVFoundation ever calls them off the main thread).
    nonisolated static func callbacks(for c: UtteranceCollector)
        -> (@Sendable (AVAudioBuffer) -> Void, @Sendable ([AVSpeechSynthesisMarker]) -> Void) {
        ({ c.handle(buffer: $0) }, { c.handle(markers: $0) })
    }
}

// MARK: - Format conversion

/// Converts one utterance's buffers to the output format; flushed with `endOfStream` at the end.
/// Skips conversion when the formats already match.
private final class ParagraphConverter {
    private let source: AVAudioFormat
    private let destination: AVAudioFormat
    private let converter: AVAudioConverter?

    init(source: AVAudioFormat, destination: AVAudioFormat) {
        self.source = source
        self.destination = destination
        converter = source == destination ? nil : AVAudioConverter(from: source, to: destination)
    }

    func convert(_ input: AVAudioPCMBuffer?, endOfStream: Bool, sink: (AVAudioPCMBuffer) throws -> Void) throws {
        guard let converter else {
            if source != destination { throw RenderError.encodingFailed("Cannot convert the voice's audio format.") }
            if let input { try sink(input) }
            return
        }
        final class Feed: @unchecked Sendable {
            var input: AVAudioPCMBuffer?
            var provided: Bool
            init(_ input: AVAudioPCMBuffer?) { self.input = input; provided = input == nil }
        }
        let feed = Feed(input)
        let ratio = destination.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount(Double(input?.frameLength ?? 0) * ratio) + 4096
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: capacity) else {
                throw RenderError.encodingFailed("Out of memory.")
            }
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, outStatus in
                if !feed.provided, let input = feed.input {
                    feed.provided = true
                    outStatus.pointee = .haveData
                    return input
                }
                outStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            if out.frameLength > 0 { try sink(out) }
            switch status {
            case .haveData: continue
            case .inputRanDry, .endOfStream: return
            case .error: throw error ?? RenderError.encodingFailed("Audio conversion failed.")
            @unknown default: return
            }
        }
    }
}

// MARK: - Delegate

/// `didFinish` is the only reliable end of a `write()` utterance. Matches the utterance by identity, so a late
/// callback for a stopped utterance never finishes the next one.
private final class SynthesizerDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var current: (utterance: AVSpeechUtterance, collector: UtteranceCollector)?

    func expect(_ utterance: AVSpeechUtterance, _ collector: UtteranceCollector) {
        lock.lock(); current = (utterance, collector); lock.unlock()
    }

    func forget(_ utterance: AVSpeechUtterance) { _ = take(utterance) }

    private func take(_ utterance: AVSpeechUtterance) -> UtteranceCollector? {
        lock.lock(); defer { lock.unlock() }
        guard let current, current.utterance === utterance else { return nil }
        self.current = nil
        return current.collector
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        take(utterance)?.finish(.finished)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        take(utterance)?.finish(.synthesizerCancelled)
    }
}
