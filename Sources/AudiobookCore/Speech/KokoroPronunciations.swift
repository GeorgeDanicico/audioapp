/// Words Kokoro's English lexicon lacks or gets wrong, as Misaki phonemes (`I` = /aɪ/, `W` = /aʊ/).
/// Given to the engine before its own lexicon; only words that read one way whatever the context belong here.
/// Bump `KokoroEngine.version` whenever this table changes, so chapters already rendered are rendered again.
enum KokoroPronunciations {
    static let english: [String: String] = [
        // Not in the lexicon: the fallback guesses from "live" /laɪv/. Standalone, these are always /lɪv/;
        // "long-lived" and "short-lived" have their own lexicon entries.
        "lived": "lˈɪvd",
        "outlived": "ˌWtlˈɪvd",
        "relived": "ɹilˈɪvd",
        // Not in the lexicon: guessed as "mi-NOOTS".
        "minutes": "mˈɪnəts",
    ]
}
