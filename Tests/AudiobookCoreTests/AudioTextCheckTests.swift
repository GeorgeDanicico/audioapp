import Foundation
import Testing
@testable import AudiobookCore

@Suite("AudioTextCheck")
struct AudioTextCheckTests {
    private let text = "The ship left the harbor at dawn. Nobody on the quay waved a handkerchief. "
        + "It was a cold, grey morning, and the captain didn’t look back."

    private func missing(_ expected: String, _ transcript: String) -> [String] {
        AudioTextCheck.missingPassages(expected: expected, transcript: transcript).map(\.missing)
    }

    @Test func identicalTextHasNoMissingPassage() {
        #expect(missing(text, text).isEmpty)
        #expect(missing("", "").isEmpty)
    }

    @Test func caseApostrophesHyphensAndAccentsDoNotMatter() {
        #expect(missing("The well-known café’s owner DIDN’T re-open it.",
                        "the well known cafes owner didn't reopen it").isEmpty)
    }

    @Test func missingSentenceIsReportedWithContext() {
        let heard = "The ship left the harbor at dawn. It was a cold grey morning and the captain didn't look back."
        #expect(AudioTextCheck.missingPassages(expected: text, transcript: heard) == [
            .init(before: "ship left the harbor at dawn", missing: "Nobody on the quay waved a handkerchief",
                  after: "It was a cold, grey morning"),
        ])
    }

    @Test func missingStartAndEndAreReported() {
        #expect(AudioTextCheck.missingPassages(expected: text, transcript: "Nobody on the quay waved a handkerchief.") == [
            .init(before: "", missing: "The ship left the harbor at dawn", after: "Nobody on the quay waved a"),
            .init(before: "on the quay waved a handkerchief",
                  missing: "It was a cold, grey morning, and the captain didn’t look back", after: ""),
        ])
    }

    @Test func silentAudioLacksTheWholeText() {
        #expect(missing("One dark night we left.", "") == ["dark night we left"])
    }

    @Test func missingSentenceNextToAMisheardWordIsReported() {
        let heard = "The ship left the harbor at Don. It was a cold grey morning and the captain didn't look back."
        #expect(missing(text, heard) == ["dawn. Nobody on the quay waved a handkerchief"])
    }

    @Test func threeWordsAreReportedAndTwoAreNot() {
        #expect(missing("We met on a cold wet day in March.", "We met on a day in March.").isEmpty)
        #expect(missing("We met on a cold wet windy day in March.", "We met on a day in March.") == ["cold wet windy"])
    }

    @Test func singleMissingArticleIsNotReported() {
        #expect(missing(text, text.replacingOccurrences(of: "waved a", with: "waved")).isEmpty)
    }

    @Test func misheardWordsAreNotReported() {
        #expect(missing(text, text.replacingOccurrences(of: "quay", with: "key")).isEmpty)
        #expect(missing("They read Dostoevsky’s Notes from Underground twice.",
                        "They read dust of ski's nodes for undergrad twice.").isEmpty)
    }

    @Test(arguments: [
        ("He paid 20 thousand dollars in 1942.", "He paid $20,000 in nineteen forty-two."),
        ("He paid one hundred and twenty-five thousand dollars and fifty cents then.", "He paid $125,000.50 then."),
        ("Some twenty-five percent of the 21st century.", "Some 25% of the twenty-first century."),
        ("Then C O 2 rose by minus 5 degrees.", "Then CO2 rose by -5 degrees."),
    ])
    func numbersWrittenDifferentlyAreNotReported(expected: String, transcript: String) {
        #expect(missing(expected, transcript).isEmpty)
    }

    @Test func lettersWrittenAsOneWordAreNotReported() {
        #expect(missing("Points A, B, C, D, E are joined.", "Points ABCDE are joined.").isEmpty)
    }

    @Test func expectedTextIsTheTitleAndTheShapedParagraphs() {
        var chapter = CleanedChapter(chapterID: UUID(), title: "6. Tails", paragraphs: [
            CleanedParagraph(text: "Mr. Hale left.", sentences: [Sentence(index: 0, text: "Mr. Hale left.", chunks: [])]),
        ])
        #expect(AudioTextCheck.expectedText(of: chapter, fallbackTitle: "Other", shapeText: true)
            == "Chapter 6: Tails. Mister Hale left.")
        #expect(AudioTextCheck.expectedText(of: chapter, fallbackTitle: "Other", shapeText: false)
            == "6. Tails Mr. Hale left.")
        chapter.title = " "
        #expect(AudioTextCheck.expectedText(of: chapter, fallbackTitle: "Other", shapeText: false)
            == "Other Mr. Hale left.")
    }

    @Test func aLanguageWithoutAModelIsExplained() {
        let message = AudioTextCheck.CheckError.noSpeechModel(language: "cy").errorDescription ?? ""
        #expect(message.contains("no speech model"))
    }
}
