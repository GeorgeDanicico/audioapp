import Testing
@testable import AudiobookCore

@Suite struct SentenceSplitterTests {
    let splitter = SentenceSplitter()

    func split(_ text: String, start: Int = 0, heading: Bool = false) -> CleanedParagraph {
        splitter.split(DraftParagraph(text: text, isHeading: heading), startIndex: start)
    }

    static let marcus = "Begin the morning by saying to thyself, I shall meet with the busybody, the ungrateful, arrogant, deceitful, envious, unsocial; all this has happened to them by reason of their ignorance of what is good and evil; but I have seen the nature of the good that it is beautiful, and of the bad that it is ugly, and the nature of him who does wrong, that it is akin to me."
    static let noCuts = String(repeating: "word ", count: 60).trimmingCharacters(in: .whitespaces) + "."
    static let inputs: [String] = [
        "Hello there.", "One. Two. Three.", marcus, noCuts,
        "Mr. Smith met Dr. Jones, e.g. at the fair. See p. 12 for details.",
        "\"I will not go,\" he said. \"Stop.\" She left.",
        "He walked (slowly, carefully, with a cane, and a hat, and a bag, and a coat, and a scarf, and a dog, and a very long list of other things; all of them heavy) home, and sat down to a quiet supper at the old table by the window.",
    ]

    @Test func shortParagraph() {
        let p = split("The sun rose over the hills.")
        #expect(p.sentences.count == 1)
        #expect(p.sentences[0].index == 0)
        #expect(p.sentences[0].text == "The sun rose over the hills.")
        #expect(p.sentences[0].chunks == ["The sun rose over the hills."])
    }

    @Test func multipleSentencesWithStartIndex() {
        let p = split("It was late. The lamps were lit. Nobody came.", start: 5)
        #expect(p.sentences.map(\.index) == [5, 6, 7])
        #expect(p.sentences.map(\.text) == ["It was late.", "The lamps were lit.", "Nobody came."])
    }

    @Test func semicolonSentenceIsChunked() {
        #expect(Self.marcus.count > 300)
        let s = split(Self.marcus).sentences
        #expect(s.count == 1)
        let chunks = s[0].chunks
        #expect(chunks.count >= 2)
        #expect(chunks.allSatisfy { $0.count <= 200 })
        #expect(chunks[0].hasSuffix(";"))
        #expect(chunks.dropLast().allSatisfy { $0.count >= 80 })
    }

    @Test func longSentenceWithoutCutPointStaysWhole() {
        let s = split(Self.noCuts).sentences
        #expect(s.count == 1)
        #expect(s[0].chunks == [Self.noCuts])
    }

    @Test func abbreviationsDoNotEndSentences() {
        #expect(split("Mr. Smith arrived late.").sentences.count == 1)
        #expect(split("Dr. Jones and Mrs. Lee left.").sentences.count == 1)
        #expect(split("Use a tool, e.g. a hammer, for this.").sentences.count == 1)
        #expect(split("That is, i.e. the point.").sentences.count == 1)
        let page = split("The claim appears on p. 12 of the book. Then it ends.").sentences
        #expect(page.map(\.text) == ["The claim appears on p. 12 of the book.", "Then it ends."])
        let tolkien = split("It was written by J. R. R. Tolkien in the end. Next.").sentences
        #expect(tolkien.map(\.text) == ["It was written by J. R. R. Tolkien in the end.", "Next."])
    }

    @Test func dottedInitialsStayWithTheName() {
        let morgan = split("J.P. Morgan Asset Management once published the data. Next.").sentences
        #expect(morgan.map(\.text) == ["J.P. Morgan Asset Management once published the data.", "Next."])
        let berkeley = split("He studied literature at U.C. Berkeley. Then he left.").sentences
        #expect(berkeley.map(\.text) == ["He studied literature at U.C. Berkeley.", "Then he left."])
        // Before a common sentence opener they still end it.
        #expect(!SentenceSplitter.endsWithContinuingAbbreviation("He moved to the U.S.", next: "The rest is history."))
        #expect(SentenceSplitter.endsWithContinuingAbbreviation("He studied at U.C.", next: "Berkeley."))
        #expect(split("He moved to the U.S. and stayed.").sentences.count == 1)
    }

    @Test func etcEndsSentenceBeforeCapital() {
        let s = split("We bought apples, pears, etc. and left. Then we slept.").sentences
        #expect(s.count == 2)
    }

    @Test func quoteEndingASentence() {
        let a = split("\"I will not go,\" he said. \"Stop.\" She left.").sentences
        #expect(a.count >= 2)
        #expect(a[0].text == "\"I will not go,\" he said.")
        #expect(a.last?.text == "She left.")
        #expect(a.map(\.text).joined(separator: " ") == "\"I will not go,\" he said. \"Stop.\" She left.")
    }

    @Test func parenthesesAreNotCut() {
        let text = Self.inputs[6]
        let chunks = split(text).sentences[0].chunks
        #expect(chunks.count >= 2)
        for c in chunks {
            let open = c.filter { $0 == "(" }.count, close = c.filter { $0 == ")" }.count
            #expect(open == close)
        }
    }

    @Test func quotesAreNotCutWhenAnotherCutExists() {
        let inner = "\"" + String(repeating: "alpha, beta ", count: 12) + "gamma,\""
        let text = "He said " + inner + " and then, quietly, he walked away from the old house and did not look back at all."
        let chunks = split(text).sentences[0].chunks
        #expect(chunks.count >= 2)
        #expect(chunks.allSatisfy { $0.filter { $0 == "\"" }.count % 2 == 0 })
    }

    @Test func headingIsOneSentence() {
        let h = split("Chapter 1. The Beginning; and: more, much more", heading: true)
        #expect(h.sentences.count == 1)
        #expect(h.sentences[0].chunks == [h.sentences[0].text])
        #expect(h.isHeading)
    }

    @Test func chunksReconstructSentences() {
        for text in Self.inputs {
            for s in split(text, start: 3).sentences {
                #expect(s.chunks.joined(separator: " ") == s.text)
                #expect(s.chunks.allSatisfy { $0 == $0.trimmingCharacters(in: .whitespaces) && !$0.isEmpty })
                if s.text.count <= 200 { #expect(s.chunks == [s.text]) }
            }
        }
    }

    @Test func quotedQuestionWithSpeechTagIsOneSentence() {
        // "?" inside closing quotes followed by a lowercase speech tag: one sentence (The Psychology of Money).
        let a = split("“You want five hundred dollars?” the executive asked, pulling out cash. “Here it is.”").sentences
        #expect(a.map(\.text) == ["“You want five hundred dollars?” the executive asked, pulling out cash.", "“Here it is.”"])
        let b = split("The answer to the question, “What will they do after the war?” was now obvious. They bought.").sentences
        #expect(b.count == 2)
        // A quoted question followed by a capital still ends the sentence.
        #expect(split("“Why?” He left.").sentences.count == 2)
    }

    @Test func listNumberStaysWithItsItem() {
        let s = split("2. Low interest rates and the intentional birth of the American consumer.").sentences
        #expect(s.map(\.text) == ["2. Low interest rates and the intentional birth of the American consumer."])
        #expect(split("It rose in 2. Then it fell.").sentences.count == 2)
    }

    @Test func ellipsisAndSpacedDashesAreCutPoints() {
        // A quoted memo with " … " in the middle, no other punctuation: cut at the ellipsis.
        let memo = "We might be in some sort of recession period where we should have to be very sure of our ground as to whether recessionary forces might be in danger of getting out of hand … There is a substantial prospect which should not be overlooked that a further decline may increase the danger of a downward spiral into depression conditions."
        let m = Self.chunks(memo)
        #expect(m.count == 2 && m[0].hasSuffix("hand …"))
        let dots = memo.replacingOccurrences(of: "…", with: ". . .")
        #expect(Self.chunks(dots).first?.hasSuffix("hand . . .") == true)
        let spaced = memo.replacingOccurrences(of: "…", with: "–")
        #expect(Self.chunks(spaced).first?.hasSuffix("hand –") == true)
        // Before a parenthesis.
        let paren = memo.replacingOccurrences(of: " … There", with: " (there")
        #expect(Self.chunks(paren).count == 2 && Self.chunks(paren)[1].hasPrefix("(there"))
        // Unspaced dashes and number ranges are not cut points: the pieces must join back with one space.
        let unspaced = "If he had earned those returns for the whole seventy-year span he would be worth—please hold your breath—sixty-three quintillion nine hundred quadrillion seven hundred eighty-one trillion seven hundred eighty billion and a few million more dollars than that in 1945–1980 money."
        #expect(Self.chunks(unspaced) == [unspaced])
        for t in [memo, dots, spaced, paren] { #expect(Self.chunks(t).joined(separator: " ") == t) }
    }

    static func chunks(_ sentence: String) -> [String] { SentenceSplitter.chunks(of: sentence) }

    @Test func deterministic() {
        for text in Self.inputs {
            #expect(split(text, start: 2) == split(text, start: 2))
        }
    }
}
