import AVFoundation
import Foundation
import NaturalLanguage

// MARK: - Tunables

enum Tuning {
    static let headingSilence: Double = 0.8      // seconds after a heading
    static let paragraphSilence: Double = 0.4    // seconds between paragraphs
    static let paragraphTimeout: Double = Double(ProcessInfo.processInfo.environment["SPIKE_TIMEOUT"] ?? "") ?? 60     // watchdog per utterance
    static let outputSampleRate: Double = 22050  // canonical PCM rate fed to the AAC encoder
    static let aacBitRate = 64000
}

// MARK: - Helpers

func describe(_ f: AVAudioFormat) -> String {
    let common: String
    switch f.commonFormat {
    case .pcmFormatFloat32: common = "Float32"
    case .pcmFormatFloat64: common = "Float64"
    case .pcmFormatInt16: common = "Int16"
    case .pcmFormatInt32: common = "Int32"
    case .otherFormat: common = "other"
    @unknown default: common = "unknown"
    }
    return "\(Int(f.sampleRate)) Hz, \(f.channelCount) ch, \(common), interleaved=\(f.isInterleaved)"
}

func qualityName(_ q: AVSpeechSynthesisVoiceQuality) -> String {
    switch q {
    case .default: return "default"
    case .enhanced: return "enhanced"
    case .premium: return "premium"
    @unknown default: return "unknown(\(q.rawValue))"
    }
}

func peakRSSBytes() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int(usage.ru_maxrss) // bytes on macOS
}

func fmtBytes(_ b: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
}

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

// MARK: - Voices

func englishVoices() -> [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
}

func isPersonal(_ v: AVSpeechSynthesisVoice) -> Bool { v.voiceTraits.contains(.isPersonalVoice) }
func isNovelty(_ v: AVSpeechSynthesisVoice) -> Bool { v.voiceTraits.contains(.isNoveltyVoice) }

/// Voice engine family: modern Apple TTS (com.apple.voice.*) > Eloquence > legacy MacinTalk.
func familyRank(_ v: AVSpeechSynthesisVoice) -> Int {
    if v.identifier.hasPrefix("com.apple.voice.") { return 2 }
    if v.identifier.hasPrefix("com.apple.eloquence.") { return 1 }
    return 0
}

/// premium > enhanced > default; then modern engine family; prefer en-US; skip novelty and personal voices.
func bestVoice(_ voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
    voices.filter { !isNovelty($0) && !isPersonal($0) }
        .sorted { a, b in
            if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
            if familyRank(a) != familyRank(b) { return familyRank(a) > familyRank(b) }
            let aUS = a.language == "en-US", bUS = b.language == "en-US"
            if aUS != bUS { return aUS }
            return a.name < b.name
        }.first
}

func listVoices() {
    let all = AVSpeechSynthesisVoice.speechVoices()
    let en = englishVoices().sorted {
        ($0.quality.rawValue, $0.language, $0.name) > ($1.quality.rawValue, $1.language, $1.name)
    }
    print("Installed voices: \(all.count) total, \(en.count) English")
    print("Personal Voice authorization: \(AVSpeechSynthesizer.personalVoiceAuthorizationStatus.rawValue) (0=notDetermined 1=denied 2=unsupported 3=authorized)")
    let header = "QUALITY   PERSONAL NOVELTY LANG    NAME                        IDENTIFIER"
    print(header)
    for v in en {
        let line = [
            qualityName(v.quality).padding(toLength: 9, withPad: " ", startingAt: 0),
            (isPersonal(v) ? "yes" : "no").padding(toLength: 8, withPad: " ", startingAt: 0),
            (isNovelty(v) ? "yes" : "no").padding(toLength: 7, withPad: " ", startingAt: 0),
            v.language.padding(toLength: 7, withPad: " ", startingAt: 0),
            v.name.padding(toLength: 27, withPad: " ", startingAt: 0),
            v.identifier,
        ].joined(separator: " ")
        print(line)
    }
    if let b = bestVoice(en) {
        print("\nBest default: \(b.name) [\(b.identifier)] \(qualityName(b.quality)) \(b.language)")
    }
}

// MARK: - Text model

struct Block {
    let text: String
    let isHeading: Bool
}

func parseBlocks(_ raw: String, repeatCount: Int) -> [Block] {
    let chunks = raw.replacingOccurrences(of: "\r\n", with: "\n")
        .components(separatedBy: "\n\n")
        .map { $0.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    var blocks: [Block] = []
    var body: [Block] = []
    for (i, c) in chunks.enumerated() {
        let words = c.split(separator: " ").count
        let heading = i == 0 && words <= 12 && !(c.last.map { ".!?:;".contains($0) } ?? false)
        if heading { blocks.append(Block(text: c, isHeading: true)) } else { body.append(Block(text: c, isHeading: false)) }
    }
    for _ in 0..<max(1, repeatCount) { blocks.append(contentsOf: body) }
    return blocks
}

// MARK: - Encoding sink

/// Owns the AAC AVAudioFile and the running output frame count. Callers serialise access.
final class AudioSink {
    let outFormat: AVAudioFormat
    let file: AVAudioFile
    private(set) var framesWritten: AVAudioFramePosition = 0

    init(url: URL) throws {
        outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Tuning.outputSampleRate,
                                  channels: 1, interleaved: false)!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Tuning.outputSampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: Tuning.aacBitRate,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings,
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ buf: AVAudioPCMBuffer) throws {
        guard buf.frameLength > 0 else { return }
        try file.write(from: buf)
        framesWritten += AVAudioFramePosition(buf.frameLength)
    }

    func writeSilence(seconds: Double) throws {
        let frames = AVAudioFrameCount((seconds * outFormat.sampleRate).rounded())
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frames) else { return }
        buf.frameLength = frames // AVAudioPCMBuffer memory is zero-filled
        if let p = buf.floatChannelData?[0] { p.update(repeating: 0, count: Int(frames)) }
        try write(buf)
    }

    func close() {
        if #available(macOS 15.0, *) { file.close() }
    }
}

/// Per-utterance converter: source voice format -> canonical Float32 mono @ outputSampleRate.
/// A fresh converter is used per paragraph so it can be flushed with endOfStream.
final class ParagraphConverter {
    let src: AVAudioFormat
    let dst: AVAudioFormat
    let converter: AVAudioConverter?

    init(src: AVAudioFormat, dst: AVAudioFormat) {
        self.src = src
        self.dst = dst
        converter = (src == dst) ? nil : AVAudioConverter(from: src, to: dst)
    }

    func convert(_ input: AVAudioPCMBuffer?, endOfStream: Bool, sink: (AVAudioPCMBuffer) throws -> Void) throws {
        guard let converter else {
            if let input { try sink(input) }
            return
        }
        final class Once: @unchecked Sendable { var provided = false; var input: AVAudioPCMBuffer? }
        let once = Once()
        once.input = input
        once.provided = input == nil
        let ratio = dst.sampleRate / src.sampleRate
        let cap = AVAudioFrameCount(Double(input?.frameLength ?? 0) * ratio) + 4096
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: cap) else { return }
            var err: NSError?
            let status = converter.convert(to: out, error: &err) { _, outStatus in
                if !once.provided, let input = once.input {
                    once.provided = true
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
            case .error: throw err ?? NSError(domain: "convert", code: -1)
            @unknown default: return
            }
        }
    }
}

// MARK: - Per-paragraph collector (touched from AVSpeechSynthesizer's callback thread)

struct RawMarker {
    let mark: AVSpeechSynthesisMarker.Mark
    let byteSampleOffset: Int     // as delivered: BYTES, relative to the current internal chunk
    let chunkIndex: Int
    let absoluteSourceFrame: Int  // chunkBase + byteSampleOffset / bytesPerFrame
    let range: NSRange
}

let spikeDebug = ProcessInfo.processInfo.environment["SPIKE_DEBUG"] != nil

final class ParagraphCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var finished = false

    let sink: AudioSink
    var converter: ParagraphConverter?
    var timedOut = false
    var error: Error?
    var bufferCount = 0
    var sourceFrames: AVAudioFramePosition = 0
    var firstFormat: AVAudioFormat?
    var formatsSeen = Set<String>()
    var markers: [RawMarker] = []
    var callbackOnMainThread: Bool?
    var nonPCMBuffers = 0
    var lateBuffers = 0
    /// AVSpeechSynthesizer splits long utterances into internal chunks. Each chunk ends with a
    /// zero-length buffer and marker offsets restart at 0 for the next chunk.
    var zeroLengthBuffers = 0
    var chunkBaseFrames: AVAudioFramePosition = 0
    var chunkFrameLengths: [AVAudioFramePosition] = []

    init(sink: AudioSink) { self.sink = sink }

    func setContinuation(_ c: CheckedContinuation<Void, Never>) {
        lock.lock(); continuation = c; lock.unlock()
    }

    /// Called from the delegate's didFinish (true completion) or the watchdog.
    func finish(timedOut t: Bool) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        if !t {
            do { try converter?.convert(nil, endOfStream: true) { try sink.write($0) } } catch { self.error = error }
        }
        finished = true
        if t { timedOut = true }
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume()
    }

    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }

    func handle(buffer: AVAudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if finished { lateBuffers += 1; return }  // after completion / watchdog: dropped, counted
        if callbackOnMainThread == nil { callbackOnMainThread = Thread.isMainThread }
        guard let pcm = buffer as? AVAudioPCMBuffer else { nonPCMBuffers += 1; return }
        if pcm.frameLength == 0 {
            // End of an internal chunk, NOT necessarily end of the utterance.
            zeroLengthBuffers += 1
            chunkFrameLengths.append(sourceFrames - chunkBaseFrames)
            chunkBaseFrames = sourceFrames
            if spikeDebug { log("    zero-length buffer #\(zeroLengthBuffers) at srcFrames=\(sourceFrames)") }
            return
        }
        bufferCount += 1
        sourceFrames += AVAudioFramePosition(pcm.frameLength)
        formatsSeen.insert(describe(pcm.format))
        do {
            if converter == nil {
                firstFormat = pcm.format
                converter = ParagraphConverter(src: pcm.format, dst: sink.outFormat)
            }
            try converter!.convert(pcm, endOfStream: false) { try sink.write($0) }
        } catch {
            self.error = error
        }
    }

    func handle(markers ms: [AVSpeechSynthesisMarker]) {
        lock.lock()
        defer { lock.unlock() }
        let bpf = Int(firstFormat?.streamDescription.pointee.mBytesPerFrame ?? 4)
        for m in ms {
            let abs = Int(chunkBaseFrames) + m.byteSampleOffset / max(bpf, 1)
            if spikeDebug { log("    marker \(m.mark.rawValue) off=\(m.byteSampleOffset) chunk=\(zeroLengthBuffers) abs=\(abs) range=\(m.textRange) srcFrames=\(sourceFrames)") }
            markers.append(RawMarker(mark: m.mark, byteSampleOffset: m.byteSampleOffset, chunkIndex: zeroLengthBuffers,
                                     absoluteSourceFrame: abs, range: m.textRange))
        }
    }

    /// Built in a nonisolated context so the closures are NOT inferred @MainActor.
    /// (In Swift 6 mode a closure literal formed inside a @MainActor func gets a runtime
    /// isolation check and traps when AVFoundation calls it on its own queue.)
    nonisolated static func callbacks(for c: ParagraphCollector)
        -> (@Sendable (AVAudioBuffer) -> Void, @Sendable ([AVSpeechSynthesisMarker]) -> Void) {
        ({ c.handle(buffer: $0) }, { c.handle(markers: $0) })
    }
}

// MARK: - Delegate probe

/// didFinish is the ONLY reliable end-of-utterance signal for write(): zero-length buffers
/// arrive once per internal chunk. Delegate callbacks fire for write() too (on the main thread here).
final class SynthDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var current: (utterance: AVSpeechUtterance, collector: ParagraphCollector)?
    var didFinishOnMain: Bool?

    func expect(_ u: AVSpeechUtterance, _ c: ParagraphCollector) { lock.lock(); current = (u, c); lock.unlock() }

    private func take(_ u: AVSpeechUtterance) -> ParagraphCollector? {
        lock.lock(); defer { lock.unlock() }
        guard let cur = current, cur.utterance === u else { return nil }
        current = nil
        return cur.collector
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        if spikeDebug { log("    delegate didStart main=\(Thread.isMainThread)") }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        if spikeDebug { log("    delegate didFinish main=\(Thread.isMainThread)") }
        lock.lock(); if didFinishOnMain == nil { didFinishOnMain = Thread.isMainThread }; lock.unlock()
        take(u)?.finish(timedOut: false)
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        if spikeDebug { log("    delegate didCancel") }
        take(u)?.finish(timedOut: true)
    }
}

// MARK: - Renderer

struct SentenceTiming: Codable {
    let index: Int
    let text: String
    let startSeconds: Double
}

struct ParagraphReport {
    let index: Int
    let words: Int
    let audioSeconds: Double
    let wallSeconds: Double
    let timedOut: Bool
    let sentenceMarkers: Int
    let wordMarkers: Int
    let nlSentences: Int
    let usedFallback: Bool
    let chunks: Int
}

@MainActor
final class Renderer {
    let synth = AVSpeechSynthesizer()
    let delegate = SynthDelegate()
    let voice: AVSpeechSynthesisVoice
    let sink: AudioSink
    var timings: [SentenceTiming] = []           // chosen source
    var sentenceMarkerTimings: [SentenceTiming] = [] // raw engine sentence markers, for comparison
    var reports: [ParagraphReport] = []
    var formats = Set<String>()
    var callbackThread: String = "?"
    var timeouts = 0
    var fallbackParagraphs = 0
    var markerCountMismatch = 0       // paragraphs where #sentence markers != #NLTokenizer sentences
    var extraSentenceSplits = 0       // sentence markers not starting at an NLTokenizer sentence start
    var nlSentencesWithoutMarker = 0
    var maxSentenceVsWordDelta = 0.0  // |sentence-marker time - first-word-marker time| for matched sentences
    var markersPastAudio = 0
    var lateBuffers = 0
    var zeroLengthBuffers = 0
    let timingSource: String
    let rate: Float?
    let paragraphPause: Double
    let headingPause: Double
    let sentencePause: Double

    init(voice: AVSpeechSynthesisVoice, sink: AudioSink, timingSource: String,
         rate: Float? = nil, paragraphPause: Double = Tuning.paragraphSilence, headingPause: Double = Tuning.headingSilence,
         sentencePause: Double = 0) {
        self.sentencePause = sentencePause
        self.timingSource = timingSource
        self.rate = rate
        self.paragraphPause = paragraphPause
        self.headingPause = headingPause
        self.voice = voice
        self.sink = sink
        synth.delegate = delegate
    }

    func render(blocks: [Block]) async throws {
        for (i, block) in blocks.enumerated() {
            try await renderParagraph(index: i, block: block)
            if i < blocks.count - 1 {
                try sink.writeSilence(seconds: block.isHeading ? headingPause : paragraphPause)
            }
        }
    }

    private func renderParagraph(index: Int, block: Block) async throws {
        let paragraphStartFrames = sink.framesWritten
        let paragraphStartSeconds = Double(paragraphStartFrames) / sink.outFormat.sampleRate
        // With a sentence pause the utterance is SSML; marker ranges then may not map onto block.text (listening tests only).
        let utterance = (sentencePause > 0 && !block.isHeading
            ? AVSpeechUtterance(ssmlRepresentation: ssmlWithSentenceBreaks(block.text, pause: sentencePause)) : nil)
            ?? AVSpeechUtterance(string: block.text)
        utterance.voice = voice
        if let rate { utterance.rate = rate }
        let collector = ParagraphCollector(sink: sink)
        let (onBuffer, onMarkers) = ParagraphCollector.callbacks(for: collector)

        let t0 = Date()
        let watchdog = Task { @MainActor [synth] in
            try? await Task.sleep(for: .seconds(Tuning.paragraphTimeout))
            if Task.isCancelled { return }
            if !collector.isFinished {
                log("  !! watchdog fired on paragraph \(index) after \(Tuning.paragraphTimeout)s")
                synth.stopSpeaking(at: .immediate)
                collector.finish(timedOut: true)
            }
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            collector.setContinuation(cont)
            delegate.expect(utterance, collector)
            synth.write(utterance, toBufferCallback: onBuffer, toMarkerCallback: onMarkers)
        }
        watchdog.cancel()
        let wall = Date().timeIntervalSince(t0)
        if let e = collector.error { throw e }
        if collector.timedOut { timeouts += 1 }
        formats.formUnion(collector.formatsSeen)
        if let m = collector.callbackOnMainThread { callbackThread = m ? "main thread" : "background thread" }

        // --- marker analysis ---
        // byteSampleOffset is in BYTES (not frames) and restarts at 0 for each internal chunk;
        // the collector already turned it into an absolute source frame.
        let srcRate = collector.firstFormat?.sampleRate ?? sink.outFormat.sampleRate
        func seconds(_ frame: Int) -> Double { paragraphStartSeconds + Double(frame) / srcRate }
        let ns = block.text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        // SSML utterances report ranges in the SSML string, not block.text: keep only ranges that fit the text.
        let usable = collector.markers.filter { NSMaxRange($0.range) <= ns.length }
        let sentenceMarks = usable.filter { $0.mark == .sentence }
        let wordMarks = usable.filter { $0.mark == .word }
        markersPastAudio += collector.markers.filter { $0.absoluteSourceFrame > Int(collector.sourceFrames) }.count
        lateBuffers += collector.lateBuffers
        zeroLengthBuffers += collector.zeroLengthBuffers

        // NLTokenizer sentences + first word marker inside each -> start time ("words" source).
        let tok = NLTokenizer(unit: .sentence)
        tok.string = block.text
        let nlRanges = tok.tokens(for: block.text.startIndex..<block.text.endIndex).map { NSRange($0, in: block.text) }
        var byWords: [(NSRange, Double)] = []
        for r in nlRanges {
            let w = wordMarks.first { $0.range.location >= r.location && $0.range.location < NSMaxRange(r) }
            let start = w.map { seconds($0.absoluteSourceFrame) } ?? (byWords.last?.1 ?? paragraphStartSeconds)
            byWords.append((r, start))
        }

        // Sentence markers ("sentence" source). Validate ranges.
        let sentenceValid = !sentenceMarks.isEmpty && sentenceMarks.allSatisfy {
            NSEqualRanges(NSIntersectionRange($0.range, fullRange), $0.range)
        }
        var bySentence: [(NSRange, Double)] = sentenceMarks.map { ($0.range, seconds($0.absoluteSourceFrame)) }
        bySentence.sort { $0.1 < $1.1 }
        if sentenceMarks.count != nlRanges.count { markerCountMismatch += 1 }
        func trimmedStart(_ r: NSRange) -> Int {
            var loc = r.location
            while loc < NSMaxRange(r), let u = UnicodeScalar(ns.character(at: loc)), CharacterSet.whitespacesAndNewlines.contains(u) { loc += 1 }
            return loc
        }
        let nlStarts = Dictionary(byWords.map { (trimmedStart($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
        var matchedStarts = Set<Int>()
        for (r, t) in bySentence {
            if let tw = nlStarts[trimmedStart(r)] {
                matchedStarts.insert(trimmedStart(r))
                maxSentenceVsWordDelta = max(maxSentenceVsWordDelta, abs(t - tw))
            } else {
                extraSentenceSplits += 1
                if spikeDebug { log("    extra sentence split at \(r): \"\(ns.substring(with: NSIntersectionRange(r, fullRange)).prefix(40))\"") }
            }
        }
        nlSentencesWithoutMarker += nlStarts.keys.filter { !matchedStarts.contains($0) }.count

        let useSentence = timingSource == "sentence" && sentenceValid
        let usedFallback = timingSource == "sentence" && !sentenceValid
        if !sentenceValid { fallbackParagraphs += 1 }
        for (r, start) in bySentence {
            let text = ns.substring(with: NSIntersectionRange(r, fullRange)).trimmingCharacters(in: .whitespacesAndNewlines)
            sentenceMarkerTimings.append(SentenceTiming(index: sentenceMarkerTimings.count, text: text, startSeconds: (start * 1000).rounded() / 1000))
        }
        let chosen = useSentence ? bySentence : byWords
        for (r, start) in chosen {
            let text = ns.substring(with: NSIntersectionRange(r, fullRange)).trimmingCharacters(in: .whitespacesAndNewlines)
            timings.append(SentenceTiming(index: timings.count, text: text, startSeconds: (start * 1000).rounded() / 1000))
        }

        let audioSecs = Double(sink.framesWritten - paragraphStartFrames) / sink.outFormat.sampleRate
        reports.append(ParagraphReport(
            index: index, words: block.text.split(separator: " ").count,
            audioSeconds: audioSecs, wallSeconds: wall, timedOut: collector.timedOut,
            sentenceMarkers: sentenceMarks.count, wordMarkers: wordMarks.count, nlSentences: nlRanges.count,
            usedFallback: usedFallback, chunks: collector.zeroLengthBuffers))
        log(String(format: "  para %3d  %4d words  audio %6.2fs  wall %5.2fs  RTF %5.1fx  buffers %4d  chunks %d  sentMarks %2d/%2d NL  wordMarks %4d/%4d words%@%@",
                   index, block.text.split(separator: " ").count, audioSecs, wall, audioSecs / max(wall, 0.0001),
                   collector.bufferCount, collector.zeroLengthBuffers, sentenceMarks.count, nlRanges.count, wordMarks.count,
                   block.text.split(separator: " ").count,
                   usedFallback ? "  [FALLBACK to word markers]" : "", collector.timedOut ? "  [TIMEOUT]" : ""))
    }
}

// MARK: - Metadata (passthrough export)

func addMetadata(from src: URL, to dst: URL, title: String, artist: String, album: String) async throws {
    let asset = AVURLAsset(url: src)
    guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
        throw NSError(domain: "export", code: 1, userInfo: [NSLocalizedDescriptionKey: "no passthrough export session"])
    }
    func item(_ id: AVMetadataIdentifier, _ v: String) -> AVMutableMetadataItem {
        let i = AVMutableMetadataItem()
        i.identifier = id
        i.value = v as NSString
        i.extendedLanguageTag = "und"
        return i
    }
    export.metadata = [
        item(.iTunesMetadataSongName, title),
        item(.iTunesMetadataArtist, artist),
        item(.iTunesMetadataAlbum, album),
    ]
    try await export.export(to: dst, as: .m4a)
}

// MARK: - Inspect

func inspect(_ path: String) async throws {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    let dur = try await asset.load(.duration)
    print("duration: \(String(format: "%.3f", dur.seconds)) s")
    let md = try await asset.load(.metadata)
    for item in md {
        let v = try await item.load(.stringValue)
        print("metadata \(item.identifier?.rawValue ?? "?") = \(v ?? "nil")")
    }
    if md.isEmpty { print("metadata: none") }
}

// MARK: - Render command

struct RenderOptions {
    var voiceID: String?
    var textFile: String?
    var repeatCount = 1
    var outputName = "sample"
    var noMetadata = false
    // "words" (default): NLTokenizer sentences timed by their first word marker.
    // "sentence": engine sentence markers (unreliable ranges, splits at clauses/chunks - see RESULTS.md).
    var timingSource = "words"
    var rate: Float?                 // AVSpeechUtterance.rate, 0...1; nil = system default (0.5)
    var paragraphPause = Tuning.paragraphSilence
    var headingPause = Tuning.headingSilence
    var sentencePause: Double = 0    // seconds of silence between sentences inside a paragraph (SSML <break>); 0 = none
}

/// The paragraph as SSML with a `<break>` between its NLTokenizer sentences.
func ssmlWithSentenceBreaks(_ text: String, pause: Double) -> String {
    func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    let tok = NLTokenizer(unit: .sentence)
    tok.string = text
    var parts: [String] = []
    tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
        let t = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { parts.append(esc(t)) }
        return true
    }
    return "<speak>" + parts.joined(separator: " <break time=\"\(Int(pause * 1000))ms\"/> ") + "</speak>"
}

@MainActor
func runRender(_ o: RenderOptions) async throws {
    let voices = englishVoices()
    let voice: AVSpeechSynthesisVoice
    if let id = o.voiceID {
        guard let v = AVSpeechSynthesisVoice(identifier: id) else {
            log("No voice with identifier \(id). Run `swift run SpeechSpike voices`."); exit(2)
        }
        voice = v
    } else {
        guard let v = bestVoice(voices) else { log("No English voices installed"); exit(2) }
        voice = v
    }
    let raw: String = try o.textFile.map { try String(contentsOfFile: $0, encoding: .utf8) } ?? SampleText.text
    let blocks = parseBlocks(raw, repeatCount: o.repeatCount)
    let wordCount = blocks.reduce(0) { $0 + $1.text.split(separator: " ").count }

    let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("output")
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let finalURL = outDir.appendingPathComponent("\(o.outputName).m4a")
    let tmpRaw = outDir.appendingPathComponent(".\(o.outputName).\(UUID().uuidString).raw.m4a")
    let tmpMeta = outDir.appendingPathComponent(".\(o.outputName).\(UUID().uuidString).meta.m4a")
    let timingsURL = outDir.appendingPathComponent("\(o.outputName).timings.json")

    print("Voice: \(voice.name) [\(voice.identifier)] quality=\(qualityName(voice.quality)) lang=\(voice.language)")
    print(String(format: "Rate: %.3f (default %.3f); pauses: paragraph %.2f s, heading %.2f s",
                 o.rate ?? AVSpeechUtteranceDefaultSpeechRate, AVSpeechUtteranceDefaultSpeechRate, o.paragraphPause, o.headingPause))
    if o.sentencePause > 0 { print(String(format: "Sentence pause: %.2f s (SSML; sentence timings are approximate)", o.sentencePause)) }
    print("Text: \(blocks.count) blocks (\(blocks.filter(\.isHeading).count) heading), \(wordCount) words")

    let sink = try AudioSink(url: tmpRaw)
    let renderer = Renderer(voice: voice, sink: sink, timingSource: o.timingSource,
                            rate: o.rate, paragraphPause: o.paragraphPause, headingPause: o.headingPause,
                            sentencePause: o.sentencePause)
    let t0 = Date()
    try await renderer.render(blocks: blocks)
    let renderWall = Date().timeIntervalSince(t0)
    let audioSeconds = Double(sink.framesWritten) / sink.outFormat.sampleRate
    sink.close()

    // Metadata via passthrough export; on failure keep the raw file.
    var metadataNote = "skipped"
    var produced = tmpRaw
    if !o.noMetadata {
        let tm = Date()
        do {
            try await addMetadata(from: tmpRaw, to: tmpMeta, title: blocks.first?.text ?? o.outputName,
                                  artist: "Marcus Aurelius", album: "Meditations (SpeechSpike)")
            produced = tmpMeta
            metadataNote = String(format: "ok (passthrough export %.2fs)", Date().timeIntervalSince(tm))
        } catch {
            metadataNote = "FAILED: \(error.localizedDescription)"
        }
    }
    // Atomic move into place.
    if FileManager.default.fileExists(atPath: finalURL.path) {
        _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: produced)
    } else {
        try FileManager.default.moveItem(at: produced, to: finalURL)
    }
    try? FileManager.default.removeItem(at: tmpRaw)
    try? FileManager.default.removeItem(at: tmpMeta)
    let totalWall = Date().timeIntervalSince(t0)

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    try enc.encode(renderer.timings).write(to: timingsURL, options: .atomic)
    try enc.encode(renderer.sentenceMarkerTimings).write(
        to: outDir.appendingPathComponent("\(o.outputName).timings.sentence-markers.json"), options: .atomic)

    let size = (try FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? Int) ?? 0
    let monotonic = zip(renderer.timings, renderer.timings.dropFirst()).allSatisfy { $0.startSeconds <= $1.startSeconds }
    let lastStart = renderer.timings.last?.startSeconds ?? 0

    print("")
    print("=== RESULT ===")
    print("Voice used:            \(voice.name) (\(qualityName(voice.quality)), \(voice.identifier))")
    print("Buffer formats seen:   \(renderer.formats.sorted().joined(separator: " | "))")
    print("Encoder input format:  \(describe(sink.outFormat)) -> AAC \(Tuning.aacBitRate / 1000) kbps mono")
    print("Callback thread:       buffers/markers on \(renderer.callbackThread); delegate didFinish on \(renderer.delegate.didFinishOnMain.map { $0 ? "main thread" : "background thread" } ?? "?")")
    print("Internal chunks:       \(renderer.zeroLengthBuffers) zero-length buffers across \(renderer.reports.count) utterances (late buffers after didFinish: \(renderer.lateBuffers))")
    print(String(format: "Audio duration:        %.2f s (%.2f min)", audioSeconds, audioSeconds / 60))
    print(String(format: "Render wall time:      %.2f s (synthesis+encode); total incl. metadata/move %.2f s", renderWall, totalWall))
    print(String(format: "Real-time factor:      %.1fx (audio s / wall s)", audioSeconds / renderWall))
    print(String(format: "Words/min (speech):    %.0f", Double(wordCount) / (audioSeconds / 60)))
    print("Output file:           \(finalURL.path)")
    print("Output size:           \(fmtBytes(size)) (\(size) bytes)")
    print(String(format: "Bytes per hour:        %@ (%.0f bytes)", fmtBytes(Int(Double(size) / audioSeconds * 3600)), Double(size) / audioSeconds * 3600))
    print("Metadata:              \(metadataNote)")
    print("Sentences timed:       \(renderer.timings.count); monotonic=\(monotonic); lastStart=\(String(format: "%.2f", lastStart)) < duration=\(lastStart < audioSeconds)")
    print("Timing source:         \(o.timingSource); sentence markers valid in \(renderer.reports.count - renderer.fallbackParagraphs)/\(renderer.reports.count) paragraphs (fallback in \(renderer.fallbackParagraphs))")
    print("Sentence vs NLTokenizer: count mismatch in \(renderer.markerCountMismatch) paras; extra engine splits \(renderer.extraSentenceSplits); NL sentences w/o marker \(renderer.nlSentencesWithoutMarker); max |sentenceMark - firstWordMark| = \(String(format: "%.3f", renderer.maxSentenceVsWordDelta)) s")
    print("Markers past audio end: \(renderer.markersPastAudio)")
    print("Watchdog timeouts:     \(renderer.timeouts)")
    print("Peak RSS (getrusage):  \(fmtBytes(peakRSSBytes()))")
    print("Timings JSON:          \(timingsURL.path)")
}

// MARK: - Entry

@main
struct SpeechSpike {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        let cmd = (args.first.map { !$0.hasPrefix("-") } ?? false) ? args.removeFirst() : "render"
        do {
            switch cmd {
            case "voices":
                listVoices()
            case "inspect":
                guard let p = args.first else { log("usage: inspect <file.m4a>"); exit(2) }
                try await inspect(p)
            case "render":
                var o = RenderOptions()
                var i = 0
                while i < args.count {
                    let a = args[i]
                    func next() -> String {
                        i += 1
                        guard i < args.count else { log("missing value for \(a)"); exit(2) }
                        return args[i]
                    }
                    switch a {
                    case "--voice": o.voiceID = next()
                    case "--text-file": o.textFile = next()
                    case "--repeat": o.repeatCount = Int(next()) ?? 1
                    case "--output": o.outputName = next()
                    case "--no-metadata": o.noMetadata = true
                    case "--timing-source": o.timingSource = next()
                    case "--rate": o.rate = Float(next())
                    case "--paragraph-pause": o.paragraphPause = Double(next()) ?? Tuning.paragraphSilence
                    case "--heading-pause": o.headingPause = Double(next()) ?? Tuning.headingSilence
                    case "--sentence-pause": o.sentencePause = Double(next()) ?? 0
                    default: log("unknown option \(a)"); exit(2)
                    }
                    i += 1
                }
                try await runRender(o)
            default:
                log("usage: SpeechSpike [voices | render [--voice ID] [--text-file PATH] [--repeat N] [--output NAME] [--no-metadata] [--timing-source sentence|words] [--rate 0..1] [--paragraph-pause S] [--heading-pause S] [--sentence-pause S] | inspect FILE]")
                exit(2)
            }
        } catch {
            log("ERROR: \(error)")
            exit(1)
        }
    }
}
