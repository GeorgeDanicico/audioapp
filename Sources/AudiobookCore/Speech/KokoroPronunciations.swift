import Foundation

/// Words Kokoro's English lexicon lacks or gets wrong, as Misaki phonemes (`I` = /aɪ/, `W` = /aʊ/).
/// Given to the engine before its own lexicon; only words that read one way whatever the context belong here,
/// except "live", whose adjective the shaper respells.
/// Bump `KokoroEngine.version` whenever this table or `derivedPlurals` changes, so chapters already rendered
/// are rendered again.
enum KokoroPronunciations {
    static let english: [String: String] = [
        // Not in the lexicon: the fallback guesses from "live" /laɪv/. Standalone, these are always /lɪv/;
        // "long-lived" and "short-lived" have their own lexicon entries.
        "lived": "lˈɪvd",
        "outlived": "ˌWtlˈɪvd",
        "relived": "ɹilˈɪvd",
        // Not in the lexicon: guessed as "mi-NOOTS".
        "minutes": "mˈɪnəts",
        // A heteronym, and Kokoro has no part-of-speech tagger: the lexicon gives only the adjective /laɪv/
        // ("to live a life" was read "to lyve a life"). The verb is far more common in books, so it is the
        // default; `SpeechTextShaper` respells the adjective ("went live", "live music") as "lyve".
        "live": "lˈɪv",
        "lyve": "lˈIv",
        // The shaper's respelling of the verb "lives" ("she lives here"); pinned so it never depends on a guess.
        "livs": "lˈɪvz",
    ]

    /// The lexicon file FluidAudio keeps in the Kokoro model folder.
    static func lexiconURL(in modelDirectory: URL) -> URL {
        modelDirectory.appendingPathComponent("kokoro/us_lexicon_cache.json")
    }

    /// Plurals and `-s` forms derived from their stems, for `lexicon` read from `us_lexicon_cache.json`.
    /// Nil when the file is missing or unreadable (the engine then works as before).
    static func derivedPlurals(lexiconAt url: URL) -> [String: String]? {
        struct Payload: Decodable {
            let lower: [String: [String]]
            let caseSensitive: [String: [String]]?
        }
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        return derivedPlurals(lower: payload.lower.mapValues { $0.joined() },
                              caseSensitive: Set((payload.caseSensitive ?? [:]).keys.map { $0.lowercased() }))
    }

    /// The lexicon stores most nouns only in the singular ("utility", "company", "return"), and FluidAudio
    /// derives only the possessive `'s`, so "utilities" or "companies" go to its guessing model ("YOO-tuh-luss").
    /// Kokoro's reference frontend (Misaki `stem_s`) instead reads such a word as its known stem plus the `-s`
    /// sound; this builds the same entries ahead of time: `stem+s` (not ending "ss"), then `stem+es` (longer than
    /// 4 letters) for sibilant and "-o" stems, then `stem-y+ies` (longer than 4 letters). A form already in the
    /// lexicon, in either case, is left to it.
    static func derivedPlurals(lower: [String: String], caseSensitive: Set<String>) -> [String: String] {
        var out: [String: String] = [:]
        func add(_ key: String, _ ipa: String) {
            guard lower[key] == nil, !caseSensitive.contains(key), out[key] == nil else { return }
            out[key] = ipa
        }
        let stems = lower.filter { key, ipa in
            key.count >= 2 && !ipa.isEmpty && key.allSatisfy { $0.isASCII && $0.isLetter }
        }
        for (stem, ipa) in stems where !stem.hasSuffix("s") {
            add(stem + "s", ipa + sSuffix(after: ipa))
        }
        for (stem, ipa) in stems where stem.count >= 3
            && ["s", "x", "z", "ch", "sh", "o"].contains(where: { stem.hasSuffix($0) }) {
            add(stem + "es", ipa + sSuffix(after: ipa))
        }
        for (stem, ipa) in stems where stem.count >= 3 && stem.hasSuffix("y") {
            add(String(stem.dropLast()) + "ies", ipa + sSuffix(after: ipa))
        }
        return out
    }

    /// The `-s` ending after a stem's phonemes (Misaki `Lexicon._s`): /s/ after a voiceless non-sibilant,
    /// /ᵻz/ after a sibilant, else /z/.
    static func sSuffix(after ipa: String) -> String {
        guard let last = ipa.last else { return "z" }
        if "ptkfθ".contains(last) { return "s" }
        if "szʃʒʧʤ".contains(last) { return "ᵻz" }
        return "z"
    }
}
