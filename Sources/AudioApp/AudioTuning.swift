import Foundation
import AudiobookCore

/// The user's advanced audio settings (Storage & Settings → Advanced Audio), saved in UserDefaults as JSON.
/// The defaults are the recommended values; `off` reproduces the sound from before these settings existed.
struct AudioTuning: Codable, Equatable, Sendable {
    var shapeText = true
    var pitchMultiplier: Float = 1.0
    var trimSilence = true
    var headingPause = 1.2
    var paragraphPause = 0.5
    var leadInSilence = 0.6
    var tailSilence = 1.5
    var normalizeLoudness = true
    var targetLoudness = -20.0
    var sampleRate = 22050.0
    var bitRate = 64000

    static let recommended = AudioTuning()

    static let off: AudioTuning = {
        let neutral = RenderSettings()
        return AudioTuning(shapeText: neutral.shapeText, pitchMultiplier: neutral.pitchMultiplier,
                           trimSilence: neutral.trimSilence, headingPause: neutral.headingPause,
                           paragraphPause: neutral.paragraphPause, leadInSilence: neutral.leadInSilence,
                           tailSilence: neutral.tailSilence, normalizeLoudness: neutral.normalizeLoudness,
                           targetLoudness: neutral.targetLoudness, sampleRate: neutral.sampleRate,
                           bitRate: neutral.bitRate)
    }()

    static let sampleRates: [Double] = [22050, 24000, 44100]
    static let bitRates: [Int] = [48000, 64000, 96000, 128000]

    /// The bit rates the AAC encoder accepts at `sampleRate` (mono at 24 kHz and below tops out at 64 kbps).
    static func bitRates(for sampleRate: Double) -> [Int] {
        let usable = bitRates.filter { AudioEncoder.supportedBitRate($0, sampleRate: sampleRate) == $0 }
        return usable.isEmpty ? [64000] : usable
    }

    /// The same tuning with a bit rate the encoder accepts at its sample rate: the highest offered one that
    /// is not above the current one, else the lowest.
    var withSupportedBitRate: AudioTuning {
        let usable = Self.bitRates(for: sampleRate)
        guard !usable.contains(bitRate) else { return self }
        var fixed = self
        fixed.bitRate = usable.last { $0 <= bitRate } ?? usable[0]
        return fixed
    }

    /// Render settings for a new audiobook with this tuning.
    func settings(voiceIdentifier: String?, speechRate: Float) -> RenderSettings {
        RenderSettings(voiceIdentifier: voiceIdentifier, speechRate: speechRate, headingPause: headingPause,
                       paragraphPause: paragraphPause, sampleRate: sampleRate, bitRate: bitRate,
                       pitchMultiplier: pitchMultiplier, shapeText: shapeText, trimSilence: trimSilence,
                       leadInSilence: leadInSilence, tailSilence: tailSilence,
                       normalizeLoudness: normalizeLoudness, targetLoudness: targetLoudness)
    }
}

extension AudioTuning {
    /// Missing fields (from an older app version) take the recommended values.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AudioTuning.recommended
        self.init(
            shapeText: try c.decodeIfPresent(Bool.self, forKey: .shapeText) ?? d.shapeText,
            pitchMultiplier: try c.decodeIfPresent(Float.self, forKey: .pitchMultiplier) ?? d.pitchMultiplier,
            trimSilence: try c.decodeIfPresent(Bool.self, forKey: .trimSilence) ?? d.trimSilence,
            headingPause: try c.decodeIfPresent(Double.self, forKey: .headingPause) ?? d.headingPause,
            paragraphPause: try c.decodeIfPresent(Double.self, forKey: .paragraphPause) ?? d.paragraphPause,
            leadInSilence: try c.decodeIfPresent(Double.self, forKey: .leadInSilence) ?? d.leadInSilence,
            tailSilence: try c.decodeIfPresent(Double.self, forKey: .tailSilence) ?? d.tailSilence,
            normalizeLoudness: try c.decodeIfPresent(Bool.self, forKey: .normalizeLoudness) ?? d.normalizeLoudness,
            targetLoudness: try c.decodeIfPresent(Double.self, forKey: .targetLoudness) ?? d.targetLoudness,
            sampleRate: try c.decodeIfPresent(Double.self, forKey: .sampleRate) ?? d.sampleRate,
            bitRate: try c.decodeIfPresent(Int.self, forKey: .bitRate) ?? d.bitRate)
    }
}
