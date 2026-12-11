import AVFAudio
import Foundation

/// An English voice, as shown in Settings: an installed Apple voice or a Kokoro voice.
public struct VoiceInfo: Sendable, Hashable, Identifiable {
    public enum Quality: Int, Sendable, Hashable, Comparable {
        case standard = 0, enhanced = 1, premium = 2
        public static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
    }

    /// Which synthesizer speaks the voice.
    public enum Engine: String, Sendable, Hashable {
        /// `AVSpeechSynthesizer` (`SpeechRenderer`).
        case apple
        /// Kokoro-82M through FluidAudio (`KokoroRenderer`).
        case kokoro
    }

    public var id: String { identifier }
    public var identifier: String
    public var name: String
    /// BCP 47 code, for example "en-US".
    public var language: String
    public var quality: Quality
    public var engine: Engine

    public init(identifier: String, name: String, language: String, quality: Quality, engine: Engine = .apple) {
        self.identifier = identifier; self.name = name; self.language = language; self.quality = quality
        self.engine = engine
    }
}

/// Lists and picks English voices. Novelty and Personal voices are left out.
public enum VoiceCatalog {
    /// Installed English Apple voices, best first (quality, then engine family, then en-US, then name).
    public static func englishVoices() -> [VoiceInfo] {
        rank(AVSpeechSynthesisVoice.speechVoices().map(Candidate.init(voice:)))
    }

    /// Every voice Settings offers: the Kokoro voices first, then the installed Apple voices.
    public static func allVoices() -> [VoiceInfo] { KokoroVoices.all + englishVoices() }

    /// The best installed Apple voice, or nil when there is none. A nil `RenderSettings.voiceIdentifier`
    /// (books queued before Kokoro existed) still means this voice.
    public static func bestDefault() -> VoiceInfo? { englishVoices().first }

    /// Finds a saved voice defensively. A `kokoro.` identifier is a Kokoro voice (an unknown one falls back to
    /// the default Kokoro voice). Otherwise: exact Apple identifier, else same name and language (identifiers
    /// change when the system upgrades a voice), else `bestDefault()`.
    public static func resolve(_ identifier: String?) -> VoiceInfo? {
        if KokoroVoices.isKokoro(identifier) { return resolve(identifier, in: KokoroVoices.all) }
        return resolve(identifier, in: englishVoices())
    }

    // MARK: - Pure helpers (unit-tested without installed voices)

    /// A voice as the system describes it, reduced to plain values.
    struct Candidate: Sendable, Hashable {
        var identifier: String
        var name: String
        var language: String
        var quality: VoiceInfo.Quality
        var isNovelty: Bool
        var isPersonal: Bool

        init(identifier: String, name: String, language: String, quality: VoiceInfo.Quality,
             isNovelty: Bool = false, isPersonal: Bool = false) {
            self.identifier = identifier; self.name = name; self.language = language; self.quality = quality
            self.isNovelty = isNovelty; self.isPersonal = isPersonal
        }

        init(voice: AVSpeechSynthesisVoice) {
            let quality: VoiceInfo.Quality = switch voice.quality {
            case .premium: .premium
            case .enhanced: .enhanced
            default: .standard
            }
            self.init(identifier: voice.identifier, name: voice.name, language: voice.language, quality: quality,
                      isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
                      isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
        }
    }

    /// Engine family: modern Apple TTS (`com.apple.voice.*`) 2, Eloquence 1, legacy MacinTalk and others 0.
    static func familyRank(_ identifier: String) -> Int {
        if identifier.hasPrefix("com.apple.voice.") { return 2 }
        if identifier.hasPrefix("com.apple.eloquence.") { return 1 }
        return 0
    }

    /// True for "en" and "en-XX" (any English locale).
    static func isEnglish(_ language: String) -> Bool {
        let lower = language.lowercased()
        return lower == "en" || lower.hasPrefix("en-") || lower.hasPrefix("en_")
    }

    /// Keeps English, non-novelty, non-Personal voices and sorts them best first:
    /// quality (premium > enhanced > standard), then family, then en-US, then name, then identifier.
    static func rank(_ candidates: [Candidate]) -> [VoiceInfo] {
        candidates
            .filter { isEnglish($0.language) && !$0.isNovelty && !$0.isPersonal }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality > b.quality }
                let fa = familyRank(a.identifier), fb = familyRank(b.identifier)
                if fa != fb { return fa > fb }
                let aUS = a.language == "en-US", bUS = b.language == "en-US"
                if aUS != bUS { return aUS }
                if a.name != b.name { return a.name < b.name }
                return a.identifier < b.identifier
            }
            .map { VoiceInfo(identifier: $0.identifier, name: $0.name, language: $0.language, quality: $0.quality) }
    }

    /// `resolve` over a ranked list: exact identifier, else same name and language, else the first voice.
    /// Use this with a list you already have: `englishVoices()` asks the system each time (tens of ms or more).
    public static func resolve(_ identifier: String?, in voices: [VoiceInfo]) -> VoiceInfo? {
        if KokoroVoices.isKokoro(identifier) {
            let kokoro = voices.filter { $0.engine == .kokoro }
            return kokoro.first { $0.identifier == identifier } ?? kokoro.first
        }
        guard let identifier, let saved = voices.first(where: { $0.identifier == identifier }) ?? nameMatch(identifier, in: voices)
        else { return voices.first }
        return saved
    }

    /// Identifiers end in the voice name for every family seen (`com.apple.voice.compact.en-US.Samantha`);
    /// match a stale identifier by that name and the language embedded in it, when there is one.
    private static func nameMatch(_ identifier: String, in voices: [VoiceInfo]) -> VoiceInfo? {
        let parts = identifier.split(separator: ".").map(String.init)
        guard let name = parts.last, !name.isEmpty else { return nil }
        let language = parts.first { isEnglish($0) && $0.contains("-") }
        return voices.first { voice in
            voice.identifier.split(separator: ".").last.map(String.init) == name
                && (language == nil || voice.language == language)
        } ?? voices.first { $0.name == name && (language == nil || $0.language == language) }
    }
}
