import Foundation
import Testing
@testable import AudiobookCore

@Suite("KokoroPronunciations")
struct KokoroPronunciationsTests {
    /// A slice of Kokoro's lexicon, with the entries these tests need.
    private let lexicon: [String: String] = [
        "dividend": "dˈɪvədˌɛnd", "minute": "mˈɪnət", "tax": "tˈæks", "policy": "pˈɑləsi", "day": "dˈA",
        "habit": "hˈæbət", "church": "ʧˈɜɹʧ", "house": "hˈWs", "houses": "hˈWzᵻz", "live": "lˈIv",
        "lives": "lˈIvz", "ox": "ˈɑks", "u-turn": "jˈutˌɜɹn",
    ]

    @Test func derivesMissingPluralsFromTheirStems() {
        // The Psychology of Money, "7. Freedom", last sentence: "dividends" is not in the lexicon, and the
        // engine's guess was "di-VY-dends".
        let plurals = KokoroPronunciations.plurals(of: lexicon)
        #expect(plurals["dividends"] == "dˈɪvədˌɛndz")
        #expect(plurals["minutes"] == "mˈɪnəts")
        #expect(plurals["habits"] == "hˈæbəts")
        #expect(plurals["taxes"] == "tˈæksᵻz")
        #expect(plurals["churches"] == "ʧˈɜɹʧᵻz")
        #expect(plurals["policies"] == "pˈɑləsiz")
        #expect(plurals["days"] == "dˈAz")
    }

    @Test func neverReplacesAWordTheLexiconHas() {
        let plurals = KokoroPronunciations.plurals(of: lexicon)
        // "houses" is said /haʊzɪz/, not stem + /ɪz/; "lives" (the noun) stays as the lexicon has it.
        #expect(plurals["houses"] == nil)
        #expect(plurals["lives"] == nil)
        // Stems under three letters and ones with other characters are skipped.
        #expect(plurals["oxes"] == nil)
        #expect(plurals["u-turns"] == nil)
    }

    @Test func handWrittenEntriesWinOverDerivedOnes() {
        let table = KokoroPronunciations.table(lexicon: lexicon)
        // The verb is the default for "live" ("to live a life"); the shaper's "lyve" is the adjective.
        #expect(table["live"] == "lˈɪv")
        #expect(table["lyve"] == "lˈIv")
        #expect(table["livs"] == "lˈɪvz")
        #expect(table["lived"] == "lˈɪvd")
        #expect(table["dividends"] == "dˈɪvədˌɛndz")
        // Entries the earlier fixes rely on are all still there.
        for (word, phonemes) in KokoroPronunciations.english { #expect(table[word] == phonemes) }
    }

    @Test func endingFollowsTheLastSound() {
        #expect(KokoroPronunciations.suffix(after: "kˈæt") == "s")
        #expect(KokoroPronunciations.suffix(after: "dˈɔɡ") == "z")
        #expect(KokoroPronunciations.suffix(after: "bˈʌs") == "ᵻz")
        #expect(KokoroPronunciations.pluralSpelling("boy") == "boys")
        #expect(KokoroPronunciations.pluralSpelling("story") == "stories")
        #expect(KokoroPronunciations.pluralSpelling("wish") == "wishes")
    }

    @Test func loadsTheLexiconCacheAndToleratesAMissingFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("us_lexicon_cache.json")
        try Data(#"{"lower":{"dividend":["d","ˈ","ɪ","v"]},"caseSensitive":{}}"#.utf8).write(to: url)
        #expect(KokoroPronunciations.loadLexicon(at: url) == ["dividend": "dˈɪv"])
        #expect(KokoroPronunciations.loadLexicon(at: folder.appendingPathComponent("missing.json")).isEmpty)
    }
}
