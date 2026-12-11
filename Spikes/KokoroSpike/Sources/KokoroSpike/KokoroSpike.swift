import AVFoundation
import FluidAudio
import Foundation
import NaturalLanguage

// Kokoro-82M spike: can the app render chapters with a local neural voice (Kokoro on Core ML / Neural Engine,
// through FluidAudio) instead of AVSpeechSynthesizer, at what speed, and with what sentence timings?
// See RESULTS.md for what was found.

// MARK: - Tunables

enum Tuning {
    static let headingSilence = 0.8      // seconds after a heading (same as the app)
    static let paragraphSilence = 0.4    // seconds between paragraphs (same as the app)
    static let sentenceGap = 0.25        // seconds between sentences when they are rendered one by one
    static let aacBitRate = 64000        // same as the app
    static let silenceThreshold: Float = 0.004  // |sample| below this counts as silence when trimming
}

// MARK: - Helpers

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

func peakRSSBytes() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int(usage.ru_maxrss) // bytes on macOS
}

func fmtBytes(_ b: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory) }

func outputDirectory() throws -> URL {
    let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("output")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func monotonicSeconds() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

// MARK: - Text

struct Block {
    let text: String
    let isHeading: Bool
}

/// Paragraphs are separated by blank lines; a short first line without end punctuation is a heading.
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
        let heading = i == 0 && words <= 12 && !(c.last.map { ".!?;".contains($0) } ?? false)
        if heading { blocks.append(Block(text: c, isHeading: true)) } else { body.append(Block(text: c, isHeading: false)) }
    }
    for _ in 0..<max(1, repeatCount) { blocks.append(contentsOf: body) }
    return blocks
}

func sentences(of text: String) -> [String] {
    let tokenizer = NLTokenizer(unit: .sentence)
    tokenizer.string = text
    var result: [String] = []
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
        let s = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return true }
        // Same guard as the app's SentenceSplitter: NLTokenizer splits after "St." in "St. Ives".
        if let prev = result.last, let lastWord = prev.split(separator: " ").last?.lowercased(),
           ["mr.", "mrs.", "ms.", "dr.", "st.", "prof.", "sr.", "jr.", "mt."].contains(lastWord) {
            result[result.count - 1] = prev + " " + s
        } else {
            result.append(s)
        }
        return true
    }
    return result
}

// MARK: - Audio

/// Streams mono Float32 PCM into an AAC .m4a (the app's container), at Kokoro's native 24 kHz.
final class AACSink {
    let format: AVAudioFormat
    private let file: AVAudioFile
    private(set) var framesWritten = 0

    init(url: URL, sampleRate: Double) throws {
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: Tuning.aacBitRate,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    var seconds: Double { Double(framesWritten) / format.sampleRate }

    func write(_ samples: [Float]) throws {
        guard !samples.isEmpty else { return }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
        framesWritten += samples.count
    }

    func writeSilence(seconds: Double) throws {
        try write([Float](repeating: 0, count: Int((seconds * format.sampleRate).rounded())))
    }
}

/// Cuts leading and trailing near-silence, keeping a few milliseconds so consonants are not clipped.
/// Returns the kept samples and how many were removed from the front.
func trimSilence(_ samples: [Float], sampleRate: Int) -> (samples: [Float], leading: Int) {
    guard let first = samples.firstIndex(where: { abs($0) > Tuning.silenceThreshold }),
          let last = samples.lastIndex(where: { abs($0) > Tuning.silenceThreshold }) else { return ([], 0) }
    let start = max(0, first - sampleRate * 15 / 1000)
    let end = min(samples.count, last + 1 + sampleRate * 40 / 1000)
    return (Array(samples[start..<end]), start)
}

// MARK: - Run records (output/runs.jsonl, read by `page`)

struct SentenceTiming: Codable {
    var index: Int
    var paragraph: Int
    var text: String
    var startSeconds: Double
}

struct RunRecord: Codable {
    var name: String
    var engine: String          // "kokoro" or "apple"
    var voice: String
    var mode: String            // "sentence", "paragraph" or "say"
    var sample: String
    var words: Int
    var audioSeconds: Double
    var wallSeconds: Double     // synthesis + encoding, model already loaded
    var loadSeconds: Double     // model download/compile/load + first warm-up synthesis
    var realTimeFactor: Double  // audioSeconds / wallSeconds
    var peakRSS: Int
    var file: String
    var notes: String
}

func append(_ record: RunRecord) throws {
    let url = try outputDirectory().appendingPathComponent("runs.jsonl")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var line = try encoder.encode(record)
    line.append(0x0A)
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    } else {
        try line.write(to: url)
    }
}

// MARK: - Kokoro render

struct RenderOptions {
    var voices = ["af_heart"]
    var sample = "meditations"       // "meditations", "modern" or "file"
    var textFile: String?
    var repeatCount = 1
    var mode = "sentence"            // "sentence": one synthesis per sentence; "paragraph": one per paragraph
    var speed: Float = 1.0
    var version = "v3"
    var sentenceGap = Tuning.sentenceGap
    var outputName: String?
}

func loadText(_ o: RenderOptions) throws -> String {
    if let path = o.textFile { return try String(contentsOfFile: path, encoding: .utf8) }
    return o.sample == "modern" ? SampleText.modern : SampleText.text
}

func runRender(_ o: RenderOptions) async throws {
    let blocks = parseBlocks(try loadText(o), repeatCount: o.repeatCount)
    let words = blocks.reduce(0) { $0 + $1.text.split(separator: " ").count }
    let sampleName = o.textFile.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? o.sample
    let version: KokoroAneVersion = o.version == "legacy" ? .legacy : .v3

    // One manager for all voices: the model chain is shared, voice packs are style vectors loaded per voice.
    let manager = KokoroAneManager(defaultVoice: o.voices[0], version: version)
    print("Kokoro \(version.rawValue): loading models (the first run downloads them from Hugging Face)…")
    let loadStart = monotonicSeconds()
    try await manager.initialize(preloadVoices: Set(o.voices))
    let initSeconds = monotonicSeconds() - loadStart
    let warmStart = monotonicSeconds()
    _ = try await manager.synthesizeDetailed(text: "Hello there.", voice: o.voices[0], speed: o.speed)
    let warmSeconds = monotonicSeconds() - warmStart
    print(String(format: "Loaded in %.2f s, first synthesis %.2f s", initSeconds, warmSeconds))
    print("Text: \(blocks.count) blocks, \(words) words, mode: \(o.mode), speed \(o.speed)")

    for voice in o.voices {
        let name = o.outputName.map { o.voices.count > 1 ? "\($0)-\(voice)" : $0 }
            ?? "\(sampleName)-kokoro-\(voice)-\(o.mode)\(o.repeatCount > 1 ? "-x\(o.repeatCount)" : "")"
        let outDir = try outputDirectory()
        let url = outDir.appendingPathComponent("\(name).m4a")
        try? FileManager.default.removeItem(at: url)
        let sink = try AACSink(url: url, sampleRate: 24_000)
        var timings: [SentenceTiming] = []
        var sentenceIndex = 0
        var slowest = 0.0
        var synthSeconds = 0.0
        let start = monotonicSeconds()

        for (p, block) in blocks.enumerated() {
            let parts = sentences(of: block.text)
            if o.mode == "paragraph" {
                // One call per paragraph. FluidAudio still splits it into sentences internally (v3 packs them
                // into decoder buckets), but the audio comes back joined, so sentence starts are estimated
                // from character position here.
                let t0 = monotonicSeconds()
                let r = try await manager.synthesizeDetailed(text: block.text, voice: voice, speed: o.speed)
                let dt = monotonicSeconds() - t0
                synthSeconds += dt
                slowest = max(slowest, dt)
                let (kept, _) = trimSilence(r.samples, sampleRate: r.sampleRate)
                let paragraphStart = sink.seconds
                let duration = Double(kept.count) / Double(r.sampleRate)
                let total = Double(block.text.count)
                var offset = 0
                for s in parts {
                    let at = block.text.range(of: s).map { block.text.distance(from: block.text.startIndex, to: $0.lowerBound) } ?? offset
                    offset = at
                    timings.append(SentenceTiming(index: sentenceIndex, paragraph: p, text: s,
                                                  startSeconds: paragraphStart + duration * Double(at) / max(total, 1)))
                    sentenceIndex += 1
                }
                try sink.write(kept)
            } else {
                // One call per sentence: exact sentence start times, and each call stays short.
                for (i, s) in parts.enumerated() {
                    let t0 = monotonicSeconds()
                    let r = try await manager.synthesizeDetailed(text: s, voice: voice, speed: o.speed)
                    let dt = monotonicSeconds() - t0
                    synthSeconds += dt
                    slowest = max(slowest, dt)
                    let (kept, _) = trimSilence(r.samples, sampleRate: r.sampleRate)
                    timings.append(SentenceTiming(index: sentenceIndex, paragraph: p, text: s, startSeconds: sink.seconds))
                    sentenceIndex += 1
                    try sink.write(kept)
                    if i < parts.count - 1 { try sink.writeSilence(seconds: o.sentenceGap) }
                }
            }
            if p < blocks.count - 1 {
                try sink.writeSilence(seconds: block.isHeading ? Tuning.headingSilence : Tuning.paragraphSilence)
            }
        }
        let wall = monotonicSeconds() - start
        let audio = sink.seconds
        let timingsURL = outDir.appendingPathComponent("\(name).timings.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(timings).write(to: timingsURL)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        print(String(format: "%@: %.1f s audio in %.2f s (synthesis %.2f s, slowest call %.2f s) → %.0fx real time, %@",
                     voice, audio, wall, synthSeconds, slowest, audio / wall, fmtBytes(size)))
        try append(RunRecord(
            name: name, engine: "kokoro", voice: voice, mode: o.mode, sample: sampleName, words: words,
            audioSeconds: audio, wallSeconds: wall, loadSeconds: initSeconds + warmSeconds,
            realTimeFactor: audio / wall, peakRSS: peakRSSBytes(), file: url.lastPathComponent,
            notes: "Kokoro \(version.rawValue), speed \(o.speed), \(timings.count) sentences, slowest call \(String(format: "%.2f", slowest)) s"))
    }
    print("Peak RSS: \(fmtBytes(peakRSSBytes()))")
}

// MARK: - Apple reference (same text through `say`, i.e. the system's AVSpeech voices)

func runApple(voiceName: String, sample: String, textFile: String?) async throws {
    var o = RenderOptions()
    o.sample = sample
    o.textFile = textFile
    let blocks = parseBlocks(try loadText(o), repeatCount: 1)
    // `say` pauses at the blank lines between paragraphs on its own; [[slnc]] adds the app's paragraph silence.
    let text = blocks.map(\.text).joined(separator: " [[slnc 400]]\n\n")
    let words = blocks.reduce(0) { $0 + $1.text.split(separator: " ").count }
    let outDir = try outputDirectory()
    let sampleName = textFile.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? sample
    let slug = voiceName.replacingOccurrences(of: " ", with: "")
    let name = "\(sampleName)-apple-\(slug)"
    let input = outDir.appendingPathComponent(".\(name).txt")
    try text.write(to: input, atomically: true, encoding: .utf8)
    let url = outDir.appendingPathComponent("\(name).m4a")
    try? FileManager.default.removeItem(at: url)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    process.arguments = ["-v", voiceName, "-f", input.path, "-o", url.path,
                         "--file-format=m4af", "--data-format=aac", "--bit-rate=\(Tuning.aacBitRate)"]
    let start = monotonicSeconds()
    try process.run()
    process.waitUntilExit()
    let wall = monotonicSeconds() - start
    try? FileManager.default.removeItem(at: input)
    guard process.terminationStatus == 0 else { throw NSError(domain: "say", code: Int(process.terminationStatus)) }
    let file = try AVAudioFile(forReading: url)
    let audio = Double(file.length) / file.processingFormat.sampleRate
    print(String(format: "%@: %.1f s audio in %.2f s → %.0fx real time (%.0f Hz)", voiceName, audio, wall, audio / wall,
                 file.processingFormat.sampleRate))
    try append(RunRecord(
        name: name, engine: "apple", voice: voiceName, mode: "say", sample: sampleName, words: words,
        audioSeconds: audio, wallSeconds: wall, loadSeconds: 0, realTimeFactor: audio / wall, peakRSS: 0,
        file: url.lastPathComponent, notes: "say, \(Int(file.processingFormat.sampleRate)) Hz source"))
}

// MARK: - Listening page

func runPage() throws {
    let outDir = try outputDirectory()
    let lines = (try? String(contentsOf: outDir.appendingPathComponent("runs.jsonl"), encoding: .utf8)) ?? ""
    var latest: [String: RunRecord] = [:]   // keep the last run for each file name
    var order: [String] = []
    for line in lines.split(separator: "\n") {
        guard let r = try? JSONDecoder().decode(RunRecord.self, from: Data(line.utf8)) else { continue }
        if latest[r.name] == nil { order.append(r.name) }
        latest[r.name] = r
    }
    func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    let records = order.compactMap { latest[$0] }
    var sections = ""
    for sample in Array(NSOrderedSet(array: records.map(\.sample))) as? [String] ?? [] {
        sections += "<h2>\(esc(sample))</h2>\n<table>\n<tr><th>Engine</th><th>Voice</th><th>Mode</th><th>Listen</th>"
            + "<th>Audio</th><th>Render</th><th>Speed</th></tr>\n"
        for r in records where r.sample == sample {
            sections += "<tr class=\"\(r.engine)\"><td>\(r.engine == "apple" ? "Apple" : "Kokoro")</td><td>\(esc(r.voice))</td>"
                + "<td>\(esc(r.mode))</td><td><audio controls preload=\"none\" src=\"\(esc(r.file))\"></audio></td>"
                + String(format: "<td>%.0f s</td><td>%.1f s</td><td>%.0f× real time</td></tr>\n",
                         r.audioSeconds, r.wallSeconds, r.realTimeFactor)
        }
        sections += "</table>\n"
    }
    let html = """
    <!DOCTYPE html>
    <html lang="en"><head><meta charset="utf-8"><title>Kokoro spike: listening page</title>
    <style>
    body { font: 15px/1.5 -apple-system, system-ui, sans-serif; max-width: 980px; margin: 32px auto; padding: 0 16px; color: #1d1d1f; }
    h1 { font-size: 22px; } h2 { font-size: 17px; margin-top: 28px; text-transform: capitalize; }
    table { border-collapse: collapse; width: 100%; } td, th { padding: 6px 10px; border-bottom: 1px solid #e5e5ea; text-align: left; }
    th { font-weight: 600; color: #6e6e73; font-size: 13px; } tr.apple td:first-child { color: #6e6e73; }
    audio { height: 32px; width: 300px; } p.note { color: #6e6e73; }
    @media (prefers-color-scheme: dark) { body { background: #1c1c1e; color: #f2f2f7; } td, th { border-color: #3a3a3c; } }
    </style></head><body>
    <h1>Kokoro-82M vs Apple voices</h1>
    <p class="note">Same text for every row. Kokoro runs on this Mac through FluidAudio (Core ML). “Render” is wall time with the model already loaded; “Speed” is audio length divided by render time. Generated by <code>swift run -c release KokoroSpike page</code>.</p>
    \(sections)
    </body></html>
    """
    let url = outDir.appendingPathComponent("index.html")
    try html.write(to: url, atomically: true, encoding: .utf8)
    print("Wrote \(url.path)")
}

// MARK: - Entry

@main
struct KokoroSpike {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        let cmd = (args.first.map { !$0.hasPrefix("-") } ?? false) ? args.removeFirst() : "render"
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        do {
            switch cmd {
            case "voices":
                print(KokoroAneConstants.englishVoices.filter { $0.hasPrefix("a") || $0.hasPrefix("b") }.joined(separator: "\n"))
            case "render":
                var o = RenderOptions()
                if let v = value("--voice") { o.voices = v.split(separator: ",").map(String.init) }
                if let v = value("--sample") { o.sample = v }
                o.textFile = value("--text-file")
                if let v = value("--repeat") { o.repeatCount = Int(v) ?? 1 }
                if let v = value("--mode") { o.mode = v }
                if let v = value("--speed") { o.speed = Float(v) ?? 1 }
                if let v = value("--version") { o.version = v }
                if let v = value("--sentence-gap") { o.sentenceGap = Double(v) ?? Tuning.sentenceGap }
                o.outputName = value("--output")
                try await runRender(o)
            case "apple":
                try await runApple(voiceName: value("--voice") ?? "Ava (Premium)", sample: value("--sample") ?? "meditations",
                                   textFile: value("--text-file"))
            case "page":
                try runPage()
            case "normalize":
                // Prints what Kokoro will actually say for each sentence: normalized text and phonemes.
                var o = RenderOptions()
                if let v = value("--sample") { o.sample = v }
                o.textFile = value("--text-file")
                let manager = KokoroAneManager(version: .v3)
                try await manager.initialize()
                for block in parseBlocks(try loadText(o), repeatCount: 1) {
                    for s in sentences(of: block.text) {
                        let r = try await manager.synthesizeDetailed(text: s, voice: nil, speed: 1)
                        print("TEXT:  \(s)\nSAID:  \(r.normalizedText ?? "-")\nPHON:  \(r.phonemes)\n")
                    }
                }
            default:
                log("""
                usage: KokoroSpike voices
                       KokoroSpike render [--voice af_heart,bm_george] [--sample meditations|modern] [--text-file PATH]
                                          [--repeat N] [--mode sentence|paragraph] [--speed 1.0] [--version v3|legacy]
                                          [--sentence-gap S] [--output NAME]
                       KokoroSpike apple [--voice "Ava (Premium)"] [--sample meditations|modern]
                       KokoroSpike page
                """)
                exit(2)
            }
        } catch {
            log("ERROR: \(error)")
            exit(1)
        }
    }
}
