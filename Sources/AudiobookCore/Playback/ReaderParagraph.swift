import Foundation

/// One paragraph as the reader shows it: its sentences joined by single spaces, with every word a link that names
/// its place, so a click can be turned into a time. All ranges are UTF-16, like `WordTiming`.
public struct ReaderParagraph: Identifiable, Sendable, Hashable {
    /// Position in the chapter, from 0.
    public let id: Int
    public let isHeading: Bool
    /// The text with a `wordLink` on each space-separated word.
    public let text: AttributedString
    /// The same text without links.
    public let plainText: String
    /// Chapter-wide index of the first sentence; the others follow without gaps.
    public let firstSentence: Int
    /// Where each sentence is in `plainText`.
    private let sentenceRanges: [NSRange]

    /// nil for a paragraph without sentences.
    public init?(id: Int, _ paragraph: CleanedParagraph) {
        guard let first = paragraph.sentences.first else { return nil }
        self.id = id
        isHeading = paragraph.isHeading
        firstSentence = first.index
        var text = AttributedString()
        var plainText = ""
        var ranges: [NSRange] = []
        for sentence in paragraph.sentences {
            if !ranges.isEmpty {
                text += AttributedString(" ")
                plainText += " "
            }
            ranges.append(NSRange(location: plainText.utf16.count, length: sentence.text.utf16.count))
            text += Self.linked(sentence)
            plainText += sentence.text
        }
        self.text = text
        self.plainText = plainText
        sentenceRanges = ranges
    }

    public func contains(sentence index: Int) -> Bool { sentenceRanges.indices.contains(index - firstSentence) }

    /// Where the sentence is in the paragraph; nil when it is in another one.
    public func range(ofSentence index: Int) -> NSRange? {
        contains(sentence: index) ? sentenceRanges[index - firstSentence] : nil
    }

    /// Where the highlighted word is in the paragraph; nil without one, or when its range does not fit its sentence.
    public func range(ofWordIn highlight: ReadAlongHighlight) -> NSRange? {
        guard let word = highlight.word, let sentence = range(ofSentence: highlight.sentenceIndex),
              word.location >= 0, word.length > 0, word.location <= sentence.length,
              word.length <= sentence.length - word.location else { return nil }
        return NSRange(location: sentence.location + word.location, length: word.length)
    }

    // MARK: Word links

    private static let linkScheme = "readalong"

    /// The sentence and the UTF-16 offset in it that a word link points to; nil for any other URL.
    public static func target(of link: URL) -> (sentenceIndex: Int, offset: Int)? {
        guard link.scheme == linkScheme else { return nil }
        let numbers = link.absoluteString.dropFirst(linkScheme.count + 1).split(separator: "/").compactMap { Int($0) }
        return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
    }

    private static func linked(_ sentence: Sentence) -> AttributedString {
        let text = sentence.text
        var result = AttributedString()
        var end = text.startIndex
        for word in text.split(whereSeparator: \.isWhitespace) {
            result += AttributedString(String(text[end..<word.startIndex]))
            var link = AttributedString(String(word))
            let offset = text.utf16.distance(from: text.startIndex, to: word.startIndex)
            link.link = URL(string: "\(linkScheme):\(sentence.index)/\(offset)")
            result += link
            end = word.endIndex
        }
        result += AttributedString(String(text[end...]))
        return result
    }
}
