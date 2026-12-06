import Testing
@testable import AudiobookCore

private struct NormalizeCase: CustomTestStringConvertible, Sendable {
    let input: String
    let expected: String
    var testDescription: String { "\"\(input)\" -> \"\(expected)\"" }
}

private let normalizeCases: [NormalizeCase] = [
    // Case and whitespace
    NormalizeCase(input: "The Beginning", expected: "the beginning"),
    NormalizeCase(input: "  Lots   of    space  ", expected: "lots of space"),
    NormalizeCase(input: "", expected: ""),

    // Accents, quotes, dashes, ligatures
    NormalizeCase(input: "Café Society", expected: "cafe society"),
    NormalizeCase(input: "Ümlaut Ñandú", expected: "umlaut nandu"),
    NormalizeCase(input: "The ﬁnal word", expected: "the final word"),
    NormalizeCase(input: "Oﬀice ﬂoor ﬃne ﬄ", expected: "office floor ffine ffl"),
    NormalizeCase(input: "Don’t Stop", expected: "dont stop"),
    NormalizeCase(input: "“Quoted” Title", expected: "quoted title"),
    NormalizeCase(input: "Well-Known", expected: "well known"),

    // Ampersand
    NormalizeCase(input: "Fear & Courage", expected: "fear and courage"),

    // Punctuation
    NormalizeCase(input: "Why? Because: yes!", expected: "why because yes"),
    NormalizeCase(input: "and/or", expected: "and or"),
    NormalizeCase(input: "Chapter 3:Title", expected: "title"),
    NormalizeCase(input: "Chapter 1", expected: "chapter 1"),
    NormalizeCase(input: "Chapter 10", expected: "chapter 10"),

    // Leading "chapter/part/book/section/ch./chap." + Arabic number
    NormalizeCase(input: "CHAPTER 3", expected: "chapter 3"),
    NormalizeCase(input: "Chapter 3: On the Shortness of Life", expected: "on the shortness of life"),
    NormalizeCase(input: "Chapter 12", expected: "chapter 12"),
    NormalizeCase(input: "Section 7 - Dusk", expected: "dusk"),
    NormalizeCase(input: "Ch. 4 Dawn", expected: "dawn"),
    NormalizeCase(input: "Chap. 5: Noon", expected: "noon"),

    // Leading prefix + Roman numeral
    NormalizeCase(input: "Part II — Fear & Courage", expected: "fear and courage"),
    NormalizeCase(input: "Chapter XII: Winter", expected: "winter"),
    NormalizeCase(input: "Chapter iv. Spring", expected: "spring"),
    NormalizeCase(input: "Book I", expected: "book i"),
    NormalizeCase(input: "Chapter Mild", expected: "chapter mild"),

    // Leading prefix + number word, simple ordinal, compounds
    NormalizeCase(input: "Part One", expected: "part one"),
    NormalizeCase(input: "Part one: The Beginning", expected: "the beginning"),
    NormalizeCase(input: "Chapter Twenty-One: Home", expected: "home"),
    NormalizeCase(input: "Chapter twenty one: Home", expected: "home"),
    NormalizeCase(input: "Section Forty-Two — Lost", expected: "lost"),
    NormalizeCase(input: "Part Third: Ends", expected: "ends"),
    NormalizeCase(input: "Chapter Twenty-One", expected: "chapter twenty one"),
    NormalizeCase(input: "Book Twenty", expected: "book twenty"),
    NormalizeCase(input: "First Light", expected: "first light"),

    // Prefix with nothing left keeps the full text
    NormalizeCase(input: "Chapter 3", expected: "chapter 3"),
    NormalizeCase(input: "Part One", expected: "part one"),

    // Bare leading number (1–3 digits, followed by more words)
    NormalizeCase(input: "1 The Beginning", expected: "the beginning"),
    NormalizeCase(input: "1. The Beginning", expected: "the beginning"),
    NormalizeCase(input: "12 — Title", expected: "title"),

    // Numbers that must stay
    NormalizeCase(input: "1984", expected: "1984"),
    NormalizeCase(input: "1984 and After", expected: "1984 and after"),
]

@Test(arguments: normalizeCases)
private func normalizesTitle(_ c: NormalizeCase) {
    #expect(TitleNormalizer.normalize(c.input) == c.expected)
}
