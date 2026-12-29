import Foundation
import Testing
@testable import AudiobookCore

@Suite("ReaderParagraph")
struct ReaderParagraphTests {
    /// Sentences 7 and 8. The first has an emoji (two UTF-16 units) and an accent made of two characters.
    private let paragraph = ReaderParagraph(id: 3, CleanedParagraph(text: "", sentences: [
        Sentence(index: 7, text: "He 😀 paid $20k  cafe\u{301}.", chunks: []),
        Sentence(index: 8, text: "Then he left.", chunks: []),
    ]))!

    private func word(_ location: Int, _ length: Int, sentence: Int = 7) -> NSRange? {
        paragraph.range(ofWordIn: ReadAlongHighlight(sentenceIndex: sentence,
                                                     word: NSRange(location: location, length: length)))
    }

    private func string(_ range: NSRange?) -> String? {
        range.flatMap { Range($0, in: paragraph.text) }.map { String(paragraph.text[$0].characters) }
    }

    @Test("Sentences are joined by a space and keep their text")
    func text() {
        #expect(paragraph.plainText == "He 😀 paid $20k  cafe\u{301}. Then he left.")
        #expect(String(paragraph.text.characters) == paragraph.plainText)
        #expect(paragraph.firstSentence == 7)
        #expect(string(paragraph.range(ofSentence: 7)) == "He 😀 paid $20k  cafe\u{301}.")
        #expect(string(paragraph.range(ofSentence: 8)) == "Then he left.")
        #expect(paragraph.range(ofSentence: 6) == nil)
        #expect(paragraph.range(ofSentence: 9) == nil)
        #expect(!paragraph.contains(sentence: 9))
    }

    @Test("Word ranges count UTF-16 units from the start of their sentence")
    func words() {
        #expect(string(word(11, 4)) == "$20k")
        #expect(string(word(5, 5, sentence: 8)) == "he le")
        #expect(string(word(8, 5, sentence: 8)) == "left.")
    }

    @Test("A word range that does not fit its sentence is ignored", arguments: [
        (-1, 2), (0, 0), (0, 25), (23, 5), (24, 1), (Int.max, 1), (1, Int.max),
    ])
    func badWords(location: Int, length: Int) {
        #expect(word(location, length) == nil)
    }

    @Test("Ranges that cut a character or the text do not crash")
    func cutCharacters() {
        _ = string(word(4, 1))   // half an emoji
        _ = string(word(20, 1))  // the accent alone
        #expect(Range(NSRange(location: 30, length: 100), in: paragraph.text) == nil)
    }

    @Test("Every word links to its sentence and offset")
    func links() {
        let links = paragraph.text.runs.compactMap { run -> String? in
            guard let target = run.link.flatMap(ReaderParagraph.target(of:)) else { return nil }
            return "\(target.sentenceIndex)/\(target.offset) \(paragraph.text[run.range].characters.map(String.init).joined())"
        }
        #expect(links == ["7/0 He", "7/3 😀", "7/6 paid", "7/11 $20k", "7/17 cafe\u{301}.",
                          "8/0 Then", "8/5 he", "8/8 left."])
    }

    @Test("Other URLs are not word links", arguments: ["https://example.com/1/2", "readalong:1", "readalong:a/b"])
    func otherLinks(url: String) throws {
        #expect(ReaderParagraph.target(of: try #require(URL(string: url))) == nil)
    }

    @Test("A paragraph without sentences is left out")
    func empty() {
        #expect(ReaderParagraph(id: 0, CleanedParagraph(text: "x", sentences: [])) == nil)
    }
}
