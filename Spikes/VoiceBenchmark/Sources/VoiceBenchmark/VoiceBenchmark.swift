import AudiobookCore
import Darwin
import Foundation

/// Renders a text file through the app's speech pipeline (`VoiceRouter`, then `AudioEncoder`) and reports how
/// long it takes. See README.md for the commands.
@main
struct VoiceBenchmark {
    static func main() async {
        do {
            var arguments = Array(CommandLine.arguments.dropFirst())
            let command = arguments.isEmpty ? "help" : arguments.removeFirst()
            let options = try Options(arguments)
            switch command {
            case "voices": listVoices()
            case "load": try await load(options)
            case "render": try await render(options)
            default: print(usage)
            }
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static let usage = """
    voices                              list the voices the app offers, with their identifiers
    load   --model DIR                  load the Kokoro model once and report the time
    render --voice ID --text FILE       render the text and report the time
           [--model DIR] [--runs N] [--repeat N] [--output FILE.m4a]
    """

    // MARK: - Commands

    static func listVoices() {
        for voice in VoiceCatalog.allVoices() {
            print([voice.engine.rawValue, tier(voice), voice.language, voice.name, voice.identifier]
                .joined(separator: "\t"))
        }
    }

    static func load(_ options: Options) async throws {
        let engine = KokoroEngine(directory: try options.requiredModel())
        let seconds = try await time { _ = try await engine.prepare() }
        print(String(format: "load\t%.2f s\tdisk %.0f MB\tpeak memory %.0f MB", seconds,
                     Double(engine.bytesOnDisk()) / 1e6, peakMemoryMB()))
    }

    @MainActor
    static func render(_ options: Options) async throws {
        guard let voice = VoiceCatalog.allVoices().first(where: { $0.identifier == options.voice }) else {
            throw Failure("unknown voice \(options.voice ?? "(none)"); run `voices`")
        }
        let paragraphs = try readParagraphs(options.requiredText(), copies: options.copies)
        let settings = appSettings(voice: voice.identifier)

        // Apple voices never touch the engine, so an unused placeholder folder is fine for them.
        let engine = KokoroEngine(directory: voice.engine == .kokoro
            ? try options.requiredModel() : FileManager.default.temporaryDirectory)
        let router = VoiceRouter(apple: SpeechRenderer(), kokoro: KokoroRenderer(engine: engine))

        let words = paragraphs.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        let sentences = paragraphs.reduce(0) { $0 + max(1, $1.sentences.count) }
        print("voice\t\(voice.name)\t\(voice.language)\t\(voice.engine.rawValue)\t\(tier(voice))")
        print("text\t\(words) words\t\(sentences) sentences\t\(Int(settings.sampleRate)) Hz\t\(settings.bitRate) bit/s")
        if voice.engine == .kokoro {
            print(String(format: "load\t%.2f s", try await time { _ = try await engine.prepare() }))
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceBenchmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // Run 1 includes one-time work (the first use of the voice and of each model part), so it stays apart.
        print("run\taudio s\tspeech s\tencoding s\ttotal s\tx real time")
        var speeds: [Double] = []
        for run in 1...options.runs {
            var parts: [AssemblyPart] = []
            let speech = try await time {
                for (i, paragraph) in paragraphs.enumerated() {
                    let file = work.appendingPathComponent("\(i).caf")
                    _ = try await router.render(paragraph, settings: settings, to: file)
                    let silence = i == 0 ? settings.leadInSilence
                        : paragraphs[i - 1].isHeading ? settings.headingPause : settings.paragraphPause
                    parts.append(AssemblyPart(fileURL: file, silenceBefore: silence))
                }
            }
            let destination = work.appendingPathComponent("chapter.m4a")
            let metadata = ChapterAudioMetadata(title: "\(voice.name) (\(voice.language))",
                                                bookTitle: "AudioApp voice samples", author: nil,
                                                trackNumber: 1, trackCount: 1)
            var audio = 0.0
            let encoding = try await time {
                audio = try await AudioEncoder().assemble(parts: parts, metadata: metadata, settings: settings,
                                                          to: destination).duration
            }
            let total = speech + encoding
            if run > 1 { speeds.append(audio / total) }
            print(String(format: "%d\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f", run, audio, speech, encoding, total, audio / total))
            if run == options.runs, let output = options.output {
                try FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: output)
                try FileManager.default.copyItem(at: destination, to: output)
            }
        }
        if !speeds.isEmpty {
            let sorted = speeds.sorted()
            let middle = sorted.count / 2
            let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
            print(String(format: "later runs\tmedian %.1fx\tmin %.1fx\tmax %.1fx", median, sorted[0], sorted.last!))
        }
        print(String(format: "peak memory\t%.0f MB", peakMemoryMB()))
    }

    // MARK: - Pipeline input

    /// The app's recommended values (`AudioTuning.recommended` in the app target, which this package cannot import).
    static func appSettings(voice: String) -> RenderSettings {
        RenderSettings(voiceIdentifier: voice, speechRate: 0.5, headingPause: 1.2, paragraphPause: 0.5,
                       sampleRate: 22050, bitRate: 64000, pitchMultiplier: 1, shapeText: true, trimSilence: true,
                       leadInSilence: 0.6, tailSilence: 1.5, normalizeLoudness: true, targetLoudness: -20)
    }

    /// Paragraphs are separated by empty lines. The first one is the chapter title, spoken without sentences,
    /// as `RenderQueue` does it.
    static func readParagraphs(_ file: URL, copies: Int) throws -> [CleanedParagraph] {
        let blocks = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let title = blocks.first, blocks.count > 1 else { throw Failure("the text needs a title and a paragraph") }
        var result = [CleanedParagraph(text: title, sentences: [], isHeading: true)]
        let body = Array(repeating: Array(blocks.dropFirst()), count: copies).flatMap { $0 }
        var next = 0
        for text in body {
            let paragraph = SentenceSplitter().split(DraftParagraph(text: text), startIndex: next)
            next += paragraph.sentences.count
            result.append(paragraph)
        }
        return result
    }

    // MARK: - Measuring

    /// Wall time of `work`, in seconds. Fails when the Mac slept meanwhile, because the result would be wrong.
    static func time(isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> Void) async throws -> Double {
        let awake = SuspendingClock(), wall = ContinuousClock()
        let awakeStart = awake.now, wallStart = wall.now
        try await work()
        let seconds = awake.now - awakeStart, withSleep = wall.now - wallStart
        guard withSleep - seconds < .seconds(1) else { throw Failure("the Mac went to sleep; measure again") }
        return seconds / .seconds(1)
    }

    /// Highest physical footprint of this process so far (what Activity Monitor calls Memory).
    static func peakMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.ledger_phys_footprint_peak) / 1e6 : 0
    }

    static func tier(_ voice: VoiceInfo) -> String {
        guard voice.engine == .apple else { return "Kokoro-82M" }
        return switch voice.quality {
        case .premium: "Premium"
        case .enhanced: "Enhanced"
        case .standard: "standard (compact)"
        }
    }
}

struct Failure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Options {
    var voice: String?
    var text: URL?
    var model: URL?
    var output: URL?
    var runs = 1
    var copies = 1

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        while let name = rest.popFirst() {
            guard let value = rest.popFirst() else { throw Failure("\(name) needs a value") }
            switch name {
            case "--voice": voice = value
            case "--text": text = URL(fileURLWithPath: value)
            case "--model": model = URL(fileURLWithPath: value, isDirectory: true)
            case "--output": output = URL(fileURLWithPath: value)
            case "--runs": runs = max(1, Int(value) ?? 1)
            case "--repeat": copies = max(1, Int(value) ?? 1)
            default: throw Failure("unknown option \(name)")
            }
        }
    }

    /// Explicit on purpose: loading writes compiled files into the folder, so it must never be the user's own.
    func requiredModel() throws -> URL {
        guard let model else { throw Failure("Kokoro needs --model DIR (a copy of the model, or an empty folder)") }
        return model
    }

    func requiredText() throws -> URL {
        guard let text else { throw Failure("--text FILE is missing") }
        return text
    }
}
