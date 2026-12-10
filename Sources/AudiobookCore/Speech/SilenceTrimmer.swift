import AVFAudio
import Foundation

/// Cuts the silence a voice leaves at the start and end of an utterance, so the pauses the queue adds are
/// the only gaps between paragraphs. A short margin is kept so soft onsets and decays are not clipped.
enum SilenceTrimmer {
    /// Samples at or below this level count as silence (about -50 dBFS).
    static let threshold: Float = 0.0032
    /// Margin kept before the first and after the last loud sample, in seconds.
    static let keepBefore = 0.02
    static let keepAfter = 0.08

    struct Result: Equatable {
        /// Seconds removed from the start.
        var leadingSeconds: Double
        /// Length of the file afterwards, in seconds.
        var duration: Double
    }

    /// Rewrites the CAF at `url` (16-bit cache format) without its outer silence. Returns nil, leaving the file
    /// as it is, when it holds no sound at all.
    static func trim(fileAt url: URL) throws -> Result? {
        let samples: [Float]
        let rate: Double
        do {
            let input = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            rate = input.processingFormat.sampleRate
            let length = AVAudioFrameCount(input.length)
            guard length > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: length) else {
                return nil
            }
            try input.read(into: buffer)
            guard let channel = buffer.floatChannelData?[0] else { return nil }
            samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        guard let range = soundRange(samples, sampleRate: rate) else { return nil }
        let total = Double(samples.count) / rate
        if range == samples.indices { return Result(leadingSeconds: 0, duration: total) }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1,
                                         interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(range.count)),
              let channel = out.floatChannelData?[0] else {
            throw RenderError.encodingFailed("Out of memory.")
        }
        samples[range].withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: range.count) }
        out.frameLength = AVAudioFrameCount(range.count)

        let trimmedURL = url.deletingPathExtension().appendingPathExtension("trim").appendingPathExtension("caf")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: trimmedURL) }
        let file = try AVAudioFile(forWriting: trimmedURL,
                                   settings: SpeechRenderer.cacheFileSettings(sampleRate: rate),
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: out)
        file.close()
        try fm.removeItem(at: url)
        try fm.moveItem(at: trimmedURL, to: url)
        return Result(leadingSeconds: Double(range.lowerBound) / rate, duration: Double(range.count) / rate)
    }

    /// Frames to keep: first to last sample above the threshold, widened by the margins. Nil when all silent.
    static func soundRange(_ samples: [Float], sampleRate: Double) -> Range<Int>? {
        guard let first = samples.firstIndex(where: { abs($0) > threshold }),
              let last = samples.lastIndex(where: { abs($0) > threshold }) else { return nil }
        let start = max(0, first - Int(keepBefore * sampleRate))
        let end = min(samples.count, last + 1 + Int(keepAfter * sampleRate))
        return start..<end
    }
}
