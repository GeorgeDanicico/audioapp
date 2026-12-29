import Foundation
import Testing
@testable import AudiobookCore

@Suite struct WordAlignerTests {
    /// Spoken words of the tokens with a number or "&" in them, as the renderers expand them.
    private static let expansions = [
        "$20k": "twenty thousand dollars", "20k$": "twenty thousand dollars",
        "1,250": "one thousand two hundred and fifty", "3,000": "three thousand",
        "12–15.": "twelve to fifteen", "[12]": "", "[12].": "",
        "AT&T": "A T and T", "R&D": "R and D", "Q&A": "Q and A", "&": "and",
    ]

    /// Aligns with one spoken word per second, from 0, and gives each timing as "displayed text@second".
    private func aligned(_ sentences: [String], _ spoken: String,
                         expansions: [String: String] = Self.expansions) -> [[String]] {
        let words = spoken.split(separator: " ").enumerated().map {
            WordAligner.SpokenWord(text: String($0.element), startSeconds: Double($0.offset))
        }
        let timings = WordAligner.align(sentences: sentences, spoken: words) {
            (expansions[$0] ?? $0).split(separator: " ").map(String.init)
        }
        return zip(sentences, timings).map { sentence, timings in
            timings.map {
                let text = (sentence as NSString).substring(with: NSRange(location: $0.location, length: $0.length))
                return "\(text)@\(Int($0.startSeconds))"
            }
        }
    }

    private func aligned(_ sentence: String, _ spoken: String) -> [String] {
        aligned([sentence], spoken)[0]
    }

    @Test func plainSentence() {
        #expect(aligned("The house was empty.", "The house was empty.")
            == ["The@0", "house@1", "was@2", "empty.@3"])
    }

    @Test(arguments: ["$20k", "20k$"]) func moneyOwnsAllItsSpokenWords(_ money: String) {
        #expect(aligned("He paid \(money) for it.", "He paid twenty thousand dollars for it.")
            == ["He@0", "paid@1", "\(money)@2", "for@5", "it.@6"])
    }

    @Test func andInsideANumberIsNotTheAndInTheText() {
        #expect(aligned("Between 1,250 and 3,000 people",
                        "Between one thousand two hundred and fifty and three thousand people")
            == ["Between@0", "1,250@1", "and@7", "3,000@8", "people@10"])
    }

    @Test func abbreviations() {
        #expect(aligned("Ask Dr. Smith.", "Ask Doctor Smith.") == ["Ask@0", "Dr.@1", "Smith.@2"])
        #expect(aligned("The AT&T office", "The A T and T office") == ["The@0", "AT&T@1", "office@5"])
        #expect(aligned("See pp. 12–15. Then", "See pages twelve to fifteen. Then")
            == ["See@0", "pp.@1", "12–15.@2", "Then@5"])
    }

    @Test func andInsideAnAbbreviationIsNotTheAndInTheText() {
        #expect(aligned("AT&T and Verizon", "A T and T and Verizon") == ["AT&T@0", "and@4", "Verizon@5"])
        #expect(aligned("Verizon and AT&T said", "Verizon and A T and T said")
            == ["Verizon@0", "and@1", "AT&T@2", "said@6"])
        #expect(aligned("He joined AT&T and R&D and left", "He joined A T and T and R and D and left")
            == ["He@0", "joined@1", "AT&T@2", "and@6", "R&D@7", "and@10", "left@11"])
        #expect(aligned("R&D and Q&A & sales", "R and D and Q and A and sales")
            == ["R&D@0", "and@3", "Q&A@4", "&@7", "sales@8"])
    }

    /// A number said otherwise than `expand` says still gets the time of what was said.
    @Test func numberSaidAnotherWay() {
        #expect(aligned(["in 1984 he"], "in nineteen eighty-four he",
                        expansions: ["1984": "one thousand nine hundred"]) == [["in@0", "1984@1", "he@3"]])
    }

    /// The second half of the number and the word after it cannot be told apart, so all of it is one group.
    @Test func tokenInAPairAndInAGap() {
        #expect(aligned(["paid 20k Dr. Smith"], "paid twenty grand doctor Smith",
                        expansions: ["20k": "twenty thousand"]) == [["paid@0", "20k Dr.@1", "Smith@4"]])
    }

    @Test func neighborsThatCannotBeToldApartAreOneGroup() {
        #expect(aligned("Ask Dr. St. John", "Ask Doctor Saint John") == ["Ask@0", "Dr. St.@1", "John@3"])
    }

    @Test func wordsThatAreNotSpokenGetNoTiming() {
        #expect(aligned("It fell [12] again.", "It fell again.") == ["It@0", "fell@1", "again.@2"])
        // Also when `expand` does not know that the mark is dropped.
        #expect(aligned(["It fell [12] again."], "It fell again.", expansions: ["[12]": "twelve"])
            == [["It@0", "fell@1", "again.@2"]])
        #expect(aligned("late — but here", "late , but here") == ["late@0", "but@2", "here@3"])
    }

    @Test func extraSpokenWordsAreIgnored() {
        #expect(aligned("Tails, you win", "Chapter Tails you win now") == ["Tails,@1", "you@2", "win@3"])
    }

    @Test func quotesCaseAndAccents() {
        #expect(aligned("“I don’t know,” she said.", "I don't know, she said.")
            == ["“I@0", "don’t@1", "know,”@2", "she@3", "said.@4"])
        #expect(aligned("A NAÏVE naïve plan", "a naive nai\u{308}ve plan") == ["A@0", "NAÏVE@1", "naïve@2", "plan@3"])
    }

    @Test func repeatedWord() {
        #expect(aligned("the cat and the dog", "the cat and the dog")
            == ["the@0", "cat@1", "and@2", "the@3", "dog@4"])
    }

    @Test func gapAtASentenceBorderStaysInTheFirstSentence() {
        #expect(aligned(["He met Dr.", "St. John left."], "He met Doctor Saint John left.")
            == [["He@0", "met@1", "Dr.@2"], ["John@4", "left.@5"]])
    }

    @Test func sentencesWithoutAGapAtTheirBorder() {
        #expect(aligned(["It cost $20k.", "", "And it broke."], "It cost twenty thousand dollars. And it broke.",
                        expansions: ["$20k.": "twenty thousand dollars."])
            == [["It@0", "cost@1", "$20k.@2"], [], ["And@5", "it@6", "broke.@7"]])
    }

    @Test func nothingSpokenOrShown() {
        #expect(aligned(["One.", "Two 1,250."], "") == [[], []])
        #expect(aligned([], "one two") == [])
        #expect(aligned(["—"], "one") == [[]])
    }

    @Test func rangesCountUTF16() {
        let timings = WordAligner.align(sentences: ["👩‍🚀 é e\u{301} go"],
                                        spoken: [.init(text: "é", startSeconds: 0), .init(text: "é", startSeconds: 1),
                                                 .init(text: "go", startSeconds: 2)], expand: { [$0] })
        // The emoji is 5 UTF-16 units, the second é is 2.
        #expect(timings == [[WordTiming(location: 6, length: 1, startSeconds: 0),
                             WordTiming(location: 8, length: 2, startSeconds: 1),
                             WordTiming(location: 11, length: 2, startSeconds: 2)]])
    }

    @Test func startsNeverGoBack() {
        let timings = WordAligner.align(sentences: ["one two", "three"],
                                        spoken: [.init(text: "one", startSeconds: 1), .init(text: "two", startSeconds: 3),
                                                 .init(text: "three", startSeconds: 2)], expand: { [$0] })
        #expect(timings.joined().map(\.startSeconds) == [1, 3, 3])
    }

    @Test func sentenceTimingsSavedWithoutWordsStayReadable() throws {
        let old = try JSONDecoder().decode(SentenceTiming.self, from: Data(#"{"index":3,"startSeconds":1.5}"#.utf8))
        #expect(old == SentenceTiming(index: 3, startSeconds: 1.5))
        #expect(old.words == nil)

        let new = SentenceTiming(index: 3, startSeconds: 1.5,
                                 words: [WordTiming(location: 0, length: 4, startSeconds: 1.5)])
        #expect(try JSONDecoder().decode(SentenceTiming.self, from: JSONEncoder().encode(new)) == new)
    }
}
