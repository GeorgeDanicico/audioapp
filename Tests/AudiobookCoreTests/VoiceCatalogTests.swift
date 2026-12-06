import Testing
import Foundation
@testable import AudiobookCore

@Suite struct VoiceCatalogTests {
    typealias C = VoiceCatalog.Candidate

    static let samantha = C(identifier: "com.apple.voice.compact.en-US.Samantha", name: "Samantha",
                            language: "en-US", quality: .standard)
    static let daniel = C(identifier: "com.apple.voice.compact.en-GB.Daniel", name: "Daniel",
                          language: "en-GB", quality: .standard)
    static let eddy = C(identifier: "com.apple.eloquence.en-US.Eddy", name: "Eddy", language: "en-US", quality: .standard)
    static let fred = C(identifier: "com.apple.speech.synthesis.voice.Fred", name: "Fred", language: "en-US",
                        quality: .standard)
    static let jamie = C(identifier: "com.apple.voice.premium.en-GB.Malcolm", name: "Jamie", language: "en-GB",
                         quality: .premium)
    static let evan = C(identifier: "com.apple.voice.enhanced.en-US.Evan", name: "Evan", language: "en-US",
                        quality: .enhanced)
    static let zarvox = C(identifier: "com.apple.speech.synthesis.voice.Zarvox", name: "Zarvox", language: "en-US",
                          quality: .standard, isNovelty: true)
    static let personal = C(identifier: "com.apple.speech.personalvoice.1", name: "Me", language: "en-US",
                            quality: .premium, isPersonal: true)
    static let thomas = C(identifier: "com.apple.voice.compact.fr-FR.Thomas", name: "Thomas", language: "fr-FR",
                          quality: .premium)

    @Test func ranksQualityThenFamilyThenUSThenName() {
        let ranked = VoiceCatalog.rank([Self.fred, Self.eddy, Self.daniel, Self.samantha, Self.evan, Self.jamie])
        #expect(ranked.map(\.name) == ["Jamie", "Evan", "Samantha", "Daniel", "Eddy", "Fred"])
    }

    @Test func sortsByNameWithinEqualRank() {
        let karen = C(identifier: "com.apple.voice.compact.en-US.Karen", name: "Karen", language: "en-US",
                      quality: .standard)
        #expect(VoiceCatalog.rank([Self.samantha, karen]).map(\.name) == ["Karen", "Samantha"])
    }

    @Test func leavesOutNoveltyPersonalAndNonEnglish() {
        let ranked = VoiceCatalog.rank([Self.zarvox, Self.personal, Self.thomas, Self.fred])
        #expect(ranked.map(\.name) == ["Fred"])
        #expect(VoiceCatalog.rank([Self.zarvox, Self.thomas]).isEmpty)
    }

    @Test func mapsValuesIntoVoiceInfo() {
        let info = VoiceCatalog.rank([Self.jamie])[0]
        #expect(info == VoiceInfo(identifier: "com.apple.voice.premium.en-GB.Malcolm", name: "Jamie",
                                  language: "en-GB", quality: .premium))
        #expect(info.id == info.identifier)
    }

    @Test func englishLanguageCodes() {
        #expect(VoiceCatalog.isEnglish("en-US"))
        #expect(VoiceCatalog.isEnglish("en-IN"))
        #expect(VoiceCatalog.isEnglish("en"))
        #expect(!VoiceCatalog.isEnglish("es-ES"))
        #expect(!VoiceCatalog.isEnglish("eng"))
    }

    // MARK: resolve

    static var voices: [VoiceInfo] { VoiceCatalog.rank([Self.samantha, Self.daniel, Self.eddy, Self.fred, Self.evan]) }

    @Test func resolvesExactIdentifier() {
        #expect(VoiceCatalog.resolve("com.apple.voice.compact.en-GB.Daniel", in: Self.voices)?.name == "Daniel")
        #expect(VoiceCatalog.resolve("com.apple.speech.synthesis.voice.Fred", in: Self.voices)?.name == "Fred")
    }

    @Test func resolvesUpgradedIdentifierBySameNameAndLanguage() {
        // The system swapped super-compact Samantha for compact Samantha (spike quirk 5).
        let resolved = VoiceCatalog.resolve("com.apple.voice.super-compact.en-US.Samantha", in: Self.voices)
        #expect(resolved?.identifier == "com.apple.voice.compact.en-US.Samantha")
        // Same name, other language: not a match, falls back to the best default.
        #expect(VoiceCatalog.resolve("com.apple.voice.compact.en-AU.Daniel", in: Self.voices)?.name == "Evan")
    }

    @Test func fallsBackToBestDefault() {
        #expect(VoiceCatalog.resolve(nil, in: Self.voices)?.name == "Evan")
        #expect(VoiceCatalog.resolve("com.example.gone", in: Self.voices)?.name == "Evan")
        #expect(VoiceCatalog.resolve(nil, in: []) == nil)
        #expect(VoiceCatalog.resolve("com.apple.voice.compact.en-US.Samantha", in: []) == nil)
    }

    // MARK: installed voices

    @Test(.enabled(if: VoiceCatalog.bestDefault() != nil))
    func installedVoicesAreEnglishRankedAndResolvable() throws {
        let voices = VoiceCatalog.englishVoices()
        let best = try #require(VoiceCatalog.bestDefault())
        #expect(voices.first == best)
        #expect(voices.allSatisfy { VoiceCatalog.isEnglish($0.language) })
        #expect(Set(voices.map(\.identifier)).count == voices.count)
        for (a, b) in zip(voices, voices.dropFirst()) { #expect(a.quality >= b.quality) }
        #expect(VoiceCatalog.resolve(nil) == best)
        if let last = voices.last { #expect(VoiceCatalog.resolve(last.identifier) == last) }
    }
}
