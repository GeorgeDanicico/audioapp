import Foundation
import Testing
@testable import AudiobookCore

@Suite struct KokoroPronunciationsTests {
    static let lower: [String: String] = [
        "utility": "jutˈɪləɾi", "quantity": "kwˈɑntəɾi", "return": "ɹətˈɜɹn", "minute": "mˈɪnət",
        "box": "bˈɑks", "hero": "hˈɪɹO", "lie": "lˈI", "lies": "lˈIz", "bus": "bˈʌs", "a": "ə",
    ]

    @Test func pluralsAreTheStemPlusTheSSound() {
        let d = KokoroPronunciations.derivedPlurals(lower: Self.lower, caseSensitive: [])
        #expect(d["utilities"] == "jutˈɪləɾiz")
        #expect(d["quantities"] == "kwˈɑntəɾiz")
        #expect(d["returns"] == "ɹətˈɜɹnz")
        #expect(d["minutes"] == "mˈɪnəts")
        #expect(d["boxes"] == "bˈɑksᵻz")
        #expect(d["heroes"] == "hˈɪɹOz")
    }

    @Test func formsTheLexiconHasAreLeftToIt() {
        let d = KokoroPronunciations.derivedPlurals(lower: Self.lower, caseSensitive: ["returns"])
        #expect(d["lies"] == nil)
        #expect(d["returns"] == nil)
        #expect(d["buss"] == nil)
        #expect(d["as"] == nil)  // one-letter stems are not used
    }

    @Test func sSound() {
        #expect(KokoroPronunciations.sSuffix(after: "kˈæt") == "s")
        #expect(KokoroPronunciations.sSuffix(after: "bˈɑs") == "ᵻz")
        #expect(KokoroPronunciations.sSuffix(after: "dˈɔɡ") == "z")
    }

    @Test func readsTheLexiconFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = KokoroPronunciations.lexiconURL(in: dir)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"lower":{"utility":["j","u","t","ˈ","ɪ","l","ə","ɾ","i"]},"caseSensitive":{}}"#.utf8).write(to: url)
        #expect(KokoroPronunciations.derivedPlurals(lexiconAt: url)?["utilities"] == "jutˈɪləɾiz")
        #expect(KokoroPronunciations.derivedPlurals(lexiconAt: dir.appendingPathComponent("none.json")) == nil)
    }

    @Test func dividendsIsDerivedFromItsStem() {
        // The Psychology of Money, "7. Freedom", last sentence: "dividends" was guessed as "di-VY-dends".
        let d = KokoroPronunciations.derivedPlurals(lower: ["dividend": "dˈɪvədˌɛnd"], caseSensitive: [])
        #expect(d["dividends"] == "dˈɪvədˌɛndz")
    }

    @Test func theVerbLiveIsTheDefaultAndLyveTheAdjective() {
        // "7. Freedom" at 6:40: "to live a life" was said with /laɪv/.
        #expect(KokoroPronunciations.english["live"] == "lˈɪv")
        #expect(KokoroPronunciations.english["lyve"] == "lˈIv")
        #expect(KokoroPronunciations.english["livs"] == "lˈɪvz")
        // The earlier fixes are still there.
        #expect(KokoroPronunciations.english["lived"] == "lˈɪvd")
        #expect(KokoroPronunciations.english["minutes"] == "mˈɪnəts")
    }
}
