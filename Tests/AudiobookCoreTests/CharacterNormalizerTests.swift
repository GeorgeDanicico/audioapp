import Testing
@testable import AudiobookCore

private struct NormalizeCase: CustomTestStringConvertible, Sendable {
    let input: String
    let expected: String
    var testDescription: String { "\"\(input)\" -> \"\(expected)\"" }
}

private struct FixCase: CustomTestStringConvertible, Sendable {
    let input: String
    let fixes: Int
    var testDescription: String { "\"\(input)\" fixes \(fixes)" }
}

private let normalizeCases: [NormalizeCase] = [
    // Ligatures U+FB00–FB06
    NormalizeCase(input: "\u{FB00}", expected: "ff"),
    NormalizeCase(input: "\u{FB01}", expected: "fi"),
    NormalizeCase(input: "\u{FB02}", expected: "fl"),
    NormalizeCase(input: "\u{FB03}", expected: "ffi"),
    NormalizeCase(input: "\u{FB04}", expected: "ffl"),
    NormalizeCase(input: "\u{FB05}", expected: "st"),
    NormalizeCase(input: "\u{FB06}", expected: "st"),
    NormalizeCase(input: "The \u{FB01}nal o\u{FB00}ice", expected: "The final office"),

    // Removed: soft hyphen, zero-width characters, BOM, NUL
    NormalizeCase(input: "co\u{AD}operate", expected: "cooperate"),
    NormalizeCase(input: "a\u{200B}b", expected: "ab"),
    NormalizeCase(input: "a\u{200C}b", expected: "ab"),
    NormalizeCase(input: "a\u{200D}b", expected: "ab"),
    NormalizeCase(input: "\u{FEFF}Start", expected: "Start"),
    NormalizeCase(input: "a\u{0}b", expected: "ab"),

    // Spaces mapped to a normal space
    NormalizeCase(input: "a\u{A0}b", expected: "a b"),
    NormalizeCase(input: "a\u{1680}b", expected: "a b"),
    NormalizeCase(input: "a\u{2000}b", expected: "a b"),
    NormalizeCase(input: "a\u{2005}b", expected: "a b"),
    NormalizeCase(input: "a\u{2009}b", expected: "a b"),
    NormalizeCase(input: "a\u{200A}b", expected: "a b"),
    NormalizeCase(input: "a\u{202F}b", expected: "a b"),
    NormalizeCase(input: "a\u{205F}b", expected: "a b"),
    NormalizeCase(input: "a\u{3000}b", expected: "a b"),
    NormalizeCase(input: "a\u{2028}b", expected: "a b"),
    NormalizeCase(input: "a\u{2029}b", expected: "a b"),

    // Collapse runs of spaces
    NormalizeCase(input: "a    b", expected: "a b"),
    NormalizeCase(input: "a \u{A0}\u{2009} b", expected: "a b"),
    NormalizeCase(input: "a \u{200B} b", expected: "a b"),

    // Trim
    NormalizeCase(input: "  hi  ", expected: "hi"),
    NormalizeCase(input: "\u{A0}hi\u{3000}", expected: "hi"),
    NormalizeCase(input: "", expected: ""),
    NormalizeCase(input: "   ", expected: ""),

    // Left alone: quotes, dashes, superscripts, fractions, compatibility forms
    NormalizeCase(input: "\"Hi\" and 'bye'", expected: "\"Hi\" and 'bye'"),
    NormalizeCase(input: "“Hi” and ‘bye’", expected: "“Hi” and ‘bye’"),
    NormalizeCase(input: "a – b — c", expected: "a – b — c"),
    NormalizeCase(input: "x² and ½", expected: "x² and ½"),
    NormalizeCase(input: "H₂O and ①", expected: "H₂O and ①"),
]

private let fixCases: [FixCase] = [
    FixCase(input: "", fixes: 0),
    FixCase(input: "plain text", fixes: 0),
    FixCase(input: "\u{FB01}", fixes: 1),
    FixCase(input: "co\u{AD}op", fixes: 1),
    FixCase(input: "a\u{200B}b", fixes: 1),
    FixCase(input: "\u{FEFF}start", fixes: 1),
    FixCase(input: "a\u{0}b", fixes: 1),
    FixCase(input: "a\u{A0}b", fixes: 1),
    FixCase(input: "a\u{2028}b", fixes: 1),
    FixCase(input: "a    b", fixes: 3),
    FixCase(input: "a \u{A0}\u{2009} b", fixes: 3),
    FixCase(input: "a \u{200B} b", fixes: 2),
    FixCase(input: "  hi  ", fixes: 4),
    FixCase(input: "\u{A0}hi", fixes: 1),
    FixCase(input: "\u{FB01} ", fixes: 2),
    FixCase(input: "   ", fixes: 3),
    FixCase(input: "x² and ½", fixes: 0),
]

private let idempotenceInputs: [String] = [
    "The \u{FB01}nal  o\u{FB00}ice\u{AD}s",
    "  a\u{A0}\u{2009}b\u{200B}\u{2028}c  ",
    "“Quoted” — x² ½ \u{3000}end",
    "",
]

@Test(arguments: normalizeCases)
private func normalizesCharacters(_ c: NormalizeCase) {
    #expect(CharacterNormalizer.normalize(c.input).text == c.expected)
    #expect(CharacterNormalizer.normalizedText(c.input) == c.expected)
}

@Test(arguments: fixCases)
private func countsFixes(_ c: FixCase) {
    #expect(CharacterNormalizer.normalize(c.input).fixes == c.fixes)
}

@Test(arguments: idempotenceInputs)
private func normalizingTwiceChangesNothing(_ input: String) {
    let once = CharacterNormalizer.normalize(input)
    let twice = CharacterNormalizer.normalize(once.text)
    #expect(twice.text == once.text)
    #expect(twice.fixes == 0)
}

@Test func superscriptAndFractionAreUnchanged() {
    let result = CharacterNormalizer.normalize("E = mc² and ¾ of ½")
    #expect(result.text == "E = mc² and ¾ of ½")
    #expect(result.fixes == 0)
}
