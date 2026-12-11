import Foundation

/// The Kokoro-82M voices the app offers (natural, on-device). Identifiers are `kokoro.<pack>`, for example
/// `kokoro.af_heart`, so they never clash with Apple voice identifiers (`com.apple.…`).
public enum KokoroVoices {
    public static let identifierPrefix = "kokoro."
    /// The default voice for new audiobooks.
    public static let defaultIdentifier = "kokoro.af_heart"

    /// English voices, best first. Grades follow the Kokoro-82M voice card (hexgrad/Kokoro-82M, VOICES.md);
    /// voices graded D or lower are left out.
    public static let all: [VoiceInfo] = [
        voice("af_heart", "Heart", "en-US"),
        voice("af_bella", "Bella", "en-US"),
        voice("af_nicole", "Nicole", "en-US"),
        voice("bf_emma", "Emma", "en-GB"),
        voice("af_aoede", "Aoede", "en-US"),
        voice("af_kore", "Kore", "en-US"),
        voice("af_sarah", "Sarah", "en-US"),
        voice("am_fenrir", "Fenrir", "en-US"),
        voice("am_michael", "Michael", "en-US"),
        voice("am_puck", "Puck", "en-US"),
        voice("bm_george", "George", "en-GB"),
        voice("bm_fable", "Fable", "en-GB"),
        voice("bf_isabella", "Isabella", "en-GB"),
        voice("af_nova", "Nova", "en-US"),
        voice("af_alloy", "Alloy", "en-US"),
    ]

    public static func isKokoro(_ identifier: String?) -> Bool {
        identifier?.hasPrefix(identifierPrefix) == true
    }

    /// The offered voice with this identifier, else nil.
    public static func voice(for identifier: String?) -> VoiceInfo? {
        guard let identifier else { return nil }
        return all.first { $0.identifier == identifier }
    }

    /// The voice pack name FluidAudio expects (`af_heart`), for a `kokoro.` identifier.
    public static func packName(_ identifier: String?) -> String? {
        guard let identifier, isKokoro(identifier) else { return nil }
        let name = String(identifier.dropFirst(identifierPrefix.count))
        return name.isEmpty ? nil : name
    }

    /// Kokoro speed for the app's speech rate (`AVSpeechUtterance.rate` scale, 0.5 = normal):
    /// 0.4…0.6 maps to 0.8…1.2, the range where Kokoro still sounds natural.
    public static func speed(forRate rate: Float) -> Float {
        min(max(1 + (rate - 0.5) * 2, 0.5), 2)
    }

    private static func voice(_ pack: String, _ name: String, _ language: String) -> VoiceInfo {
        VoiceInfo(identifier: identifierPrefix + pack, name: name, language: language, quality: .premium,
                  engine: .kokoro)
    }
}
