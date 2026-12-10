import AVFoundation
import Observation
import SwiftUI
import AudiobookCore

/// Storage & Settings → Advanced Audio: fine-tuning for new audiobooks, with a preview to compare by ear.
struct AdvancedAudioSection: View {
    @Bindable var render: RenderModel
    @State private var preview = AudioPreview()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            previewCard

            VStack(alignment: .leading, spacing: 14) {
                header("Reading", icon: "text.quote")
                ToggleRow(title: "Read text naturally",
                          detail: "Spells out abbreviations (Mr., e.g., p. 12), reads Roman numerals in headings as numbers, turns dashes into short pauses, drops citation marks like [12], and stops all-caps headings from being spelled out.",
                          isOn: $render.tuning.shapeText)
                SliderRow(title: "Pitch", value: pitchBinding, range: 0.8...1.2, step: 0.01,
                          format: { String(format: "%.2f×", $0) },
                          detail: "Slightly lower (0.95–0.98) often sounds calmer over long listening.")
            }
            .card()

            VStack(alignment: .leading, spacing: 14) {
                header("Pauses", icon: "pause.circle")
                ToggleRow(title: "Trim the voice’s own silence",
                          detail: "Voices add their own silence around each paragraph. Trimming it makes the pauses below exact and the rhythm even.",
                          isOn: $render.tuning.trimSilence)
                SliderRow(title: "After headings", value: $render.tuning.headingPause, range: 0...3, step: 0.1,
                          format: seconds)
                SliderRow(title: "Between paragraphs", value: $render.tuning.paragraphPause, range: 0...2, step: 0.05,
                          format: seconds)
                SliderRow(title: "Start of chapter", value: $render.tuning.leadInSilence, range: 0...3, step: 0.1,
                          format: seconds)
                SliderRow(title: "End of chapter", value: $render.tuning.tailSilence, range: 0...5, step: 0.1,
                          format: seconds)
            }
            .card()

            VStack(alignment: .leading, spacing: 14) {
                header("Sound", icon: "speaker.wave.2")
                ToggleRow(title: "Even out loudness",
                          detail: "Brings every chapter to the same speech level, with peaks kept below −3 dB, so volume does not jump between chapters or voices.",
                          isOn: $render.tuning.normalizeLoudness)
                SliderRow(title: "Target level", value: $render.tuning.targetLoudness, range: -24 ... -16, step: 1,
                          format: { String(format: "%.0f dB", $0) },
                          detail: "Audiobook stores ask for −23 to −18 dB. Higher is louder.")
                    .disabled(!render.tuning.normalizeLoudness)
                HStack {
                    Text("Sample rate").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Picker("Sample rate", selection: $render.tuning.sampleRate) {
                        ForEach(AudioTuning.sampleRates, id: \.self) { rate in
                            Text(String(format: "%.2f kHz", rate / 1000)).tag(rate)
                        }
                    }
                    .labelsHidden().frame(maxWidth: 160)
                }
                HStack {
                    Text("Bit rate").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Picker("Bit rate", selection: $render.tuning.bitRate) {
                        ForEach(AudioTuning.bitRates(for: render.tuning.sampleRate), id: \.self) { rate in
                            Text("\(rate / 1000) kbps").tag(rate)
                        }
                    }
                    .labelsHidden().frame(maxWidth: 160)
                }
                Text("Premium voices may sound crisper at 24 or 44.1 kHz. At 22.05 and 24 kHz the AAC encoder allows up to 64 kbps; higher bit rates need 44.1 kHz. Higher rates and bit rates make bigger files.")
                    .font(.callout).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card()

            HStack(spacing: 8) {
                Button("Reset to Recommended", systemImage: "arrow.counterclockwise") {
                    render.tuning = .recommended
                }
                .buttonStyle(.pill)
                .disabled(render.tuning == .recommended)
                Button("Turn All Off") { render.tuning = .off }
                    .buttonStyle(.pillSubtle)
                    .disabled(render.tuning == .off)
                Spacer()
            }
        }
        .onDisappear { preview.stop() }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Preview", icon: "play.circle")
            Text("Plays a short sample with your voice, speed and the settings below. Compare it with the original sound to hear what changed.")
                .font(.callout).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(label(for: .tuned), systemImage: "wand.and.stars") {
                    preview.play(.tuned, settings: render.currentSettings)
                }
                .buttonStyle(.pillPrimary)
                Button(label(for: .original), systemImage: "waveform") {
                    preview.play(.original, settings: AudioTuning.off.settings(
                        voiceIdentifier: render.voiceIdentifier, speechRate: render.speechRate))
                }
                .buttonStyle(.pill)
                if preview.phase != .idle {
                    Button("Stop", systemImage: "stop.fill") { preview.stop() }
                        .buttonStyle(.pillSubtle)
                }
                Spacer()
                if case .preparing = preview.phase { ProgressView().controlSize(.small) }
            }
            if case .failed(let message) = preview.phase {
                Text(message).font(.callout).foregroundStyle(.red)
            }
            Text("Changes apply to audiobooks you create from now on. To hear them in a book you already made, create its audiobook again: chapters made with different settings are rendered again.")
                .font(.callout).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func label(for version: AudioPreview.Version) -> String {
        let name = version == .tuned ? "Play With These Settings" : "Play Original"
        switch preview.phase {
        case .preparing(version): return "Preparing…"
        case .playing(version): return "Playing…"
        default: return name
        }
    }

    private var pitchBinding: Binding<Double> {
        Binding(get: { Double(render.tuning.pitchMultiplier) },
                set: { render.tuning.pitchMultiplier = Float(($0 * 100).rounded() / 100) })
    }

    private func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }

    private func header(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.accent)
    }
}

// MARK: - Rows

private struct ToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.callout).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Slider(value: $value, in: range, step: step).frame(maxWidth: 240)
                Text(format(value)).monospacedDigit().frame(width: 64, alignment: .trailing)
            }
            if let detail {
                Text(detail).font(.callout).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Preview

/// Renders a short sample through the real pipeline (speech, trimming, assembly, loudness) and plays it.
@MainActor
@Observable
final class AudioPreview {
    enum Version: Equatable { case tuned, original }
    enum Phase: Equatable { case idle, preparing(Version), playing(Version), failed(String) }

    private(set) var phase: Phase = .idle

    @ObservationIgnored private let renderer = SpeechRenderer()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private lazy var finish = PlayerFinish { [weak self] in
        guard let self, case .playing = self.phase else { return }
        self.phase = .idle
    }

    func play(_ version: Version, settings: RenderSettings) {
        stop()
        phase = .preparing(version)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioPreview-\(UUID().uuidString)", isDirectory: true)
        self.folder = folder
        task = Task { [weak self, renderer] in
            do {
                let url = try await Self.makeSample(settings: settings, renderer: renderer, in: folder)
                guard let self, !Task.isCancelled else { return }
                let player = try AVAudioPlayer(contentsOf: url)
                player.delegate = self.finish
                player.play()
                self.player = player
                self.phase = .playing(version)
            } catch is CancellationError {
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self?.phase = .failed(message)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        phase = .idle
    }

    private static func makeSample(settings: RenderSettings, renderer: SpeechRenderer,
                                   in folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var parts: [AssemblyPart] = []
        for (i, paragraph) in sample.enumerated() {
            let url = folder.appendingPathComponent("\(i).caf")
            _ = try await renderer.render(paragraph, settings: settings, to: url)
            // Same pause rule as RenderQueue.
            let silence = i == 0 ? settings.leadInSilence
                : (sample[i - 1].isHeading ? settings.headingPause : settings.paragraphPause)
            parts.append(AssemblyPart(fileURL: url, silenceBefore: silence))
        }
        let output = folder.appendingPathComponent("preview.m4a")
        let metadata = ChapterAudioMetadata(title: "Preview", bookTitle: "Preview", author: nil,
                                            trackNumber: 1, trackCount: 1)
        _ = try await AudioEncoder().assemble(parts: parts, metadata: metadata, settings: settings, to: output)
        return output
    }

    /// Written to exercise the text rules: a numbered all-caps heading, abbreviations, dashes, a range,
    /// a citation mark, an ellipsis, then plain prose to judge the pauses.
    private static let sample: [CleanedParagraph] = [
        CleanedParagraph(text: "CHAPTER IV", sentences: [], isHeading: true),
        CleanedParagraph(text: "Mr. Hale reached St. Anne’s in the spring of 1851 — late, as usual — with three trunks, a cello, books, etc. His letters (see vol. II, pp. 41–44) describe the journey in some detail.[12]",
                         sentences: []),
        CleanedParagraph(text: "Dr. Wren, who met him at the station, was less impressed. “He talked the whole way,” she wrote, “about tuning forks, i.e. about nothing at all...”",
                         sentences: []),
        CleanedParagraph(text: "By evening the rain had stopped. The house was quiet, the fire was low, and for the first time in weeks nobody needed anything from him.",
                         sentences: []),
    ]
}

/// Tells the preview when playback ends. AVAudioPlayer calls its delegate on the main thread.
private final class PlayerFinish: NSObject, AVAudioPlayerDelegate, Sendable {
    let onFinish: @MainActor @Sendable () -> Void

    init(_ onFinish: @escaping @MainActor @Sendable () -> Void) { self.onFinish = onFinish }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let onFinish = self.onFinish
        MainActor.assumeIsolated { onFinish() }
    }
}
