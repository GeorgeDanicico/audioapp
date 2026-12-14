import Foundation

/// Words Kokoro's English lexicon lacks or gets wrong, as Misaki phonemes (`I` = /aɪ/, `W` = /aʊ/).
/// Given to the engine before its own lexicon. Bump `KokoroEngine.version` whenever this table or the plural
/// rule changes, so chapters already rendered are rendered again.
enum KokoroPronunciations {
    /// Hand-written entries. They win over the derived plurals.
    static let english: [String: String] = [
        // Not in the lexicon: the fallback guesses from "live" /laɪv/. Standalone, these are always /lɪv/;
        // "long-lived" and "short-lived" have their own lexicon entries.
        "lived": "lˈɪvd",
        "outlived": "ˌWtlˈɪvd",
        "relived": "ɹilˈɪvd",
        // A heteronym, and Kokoro has no part-of-speech tagger: the lexicon gives only the adjective /laɪv/
        // ("to live a life" was read "to lyve a life"). The verb is far more common in books, so it is the
        // default; `SpeechTextShaper` respells the adjective ("went live", "live music") as "lyve".
        "live": "lˈɪv",
        "lyve": "lˈIv",
        // The shaper's respelling of the verb "lives" ("she lives here"); pinned so it never depends on a guess.
        "livs": "lˈɪvz",
    ]

    /// The table given to the engine: `english` over plurals derived from the lexicon (`lower`, word → phonemes).
    static func table(lexicon: [String: String]) -> [String: String] {
        plurals(of: lexicon).merging(english) { _, manual in manual }
    }

    // MARK: - Plurals

    /// Plural (and third-person) forms the lexicon lacks, built from their stems the way Misaki's `stem_s` does:
    /// "dividend" → "dividends" + /z/, "minute" → "minutes" + /s/, "tax" → "taxes" + /ᵻz/, "policy" → "policies".
    ///
    /// FluidAudio has no such rule for plain words (only for "'s"), so a missing plural went to its neural guesser,
    /// which got some badly wrong ("dividends" was said "di-VY-dends", "minutes" "mi-NOOTS"). Only forms missing
    /// from the lexicon are added, so no existing entry ("houses", "lives") changes.
    static func plurals(of lexicon: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        out.reserveCapacity(lexicon.count / 2)
        for (stem, phonemes) in lexicon {
            guard stem.count >= 3, !phonemes.isEmpty, stem.allSatisfy({ $0.isASCII && $0.isLowercase }),
                  let plural = pluralSpelling(stem), lexicon[plural] == nil else { continue }
            out[plural] = phonemes + suffix(after: phonemes)
        }
        return out
    }

    /// "box" → "boxes", "policy" → "policies", "day" → "days", "dividend" → "dividends".
    static func pluralSpelling(_ stem: String) -> String? {
        if stem.hasSuffix("s") || stem.hasSuffix("x") || stem.hasSuffix("z")
            || stem.hasSuffix("ch") || stem.hasSuffix("sh") { return stem + "es" }
        if stem.hasSuffix("y") {
            let before = stem.dropLast().last
            return before.map { "aeiou".contains($0) } == true ? stem + "s" : stem.dropLast() + "ies"
        }
        return stem + "s"
    }

    /// The -s ending after a stem's last sound: /s/ after a voiceless one, /ᵻz/ after a hissing one, else /z/.
    static func suffix(after phonemes: String) -> String {
        guard let last = phonemes.last else { return "z" }
        if "ptkfθ".contains(last) { return "s" }
        if "szʃʒʧʤ".contains(last) { return "ᵻz" }
        return "z"
    }

    // MARK: - Loading

    /// The `lower` table of Kokoro's lexicon cache (`us_lexicon_cache.json`: `{"lower": {word: [phoneme, ...]}}`),
    /// with phonemes joined. Empty when the file is missing or unreadable: only the derived plurals are lost.
    static func loadLexicon(at url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lower = root["lower"] as? [String: [String]] else { return [:] }
        return lower.mapValues { $0.joined() }
    }
}
