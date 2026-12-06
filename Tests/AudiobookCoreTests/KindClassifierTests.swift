import Testing
@testable import AudiobookCore

private struct KindCase: CustomTestStringConvertible, Sendable {
    let title: String
    let expected: ChapterKind
    var testDescription: String { "\"\(title)\" -> \(expected.rawValue)" }
}

private let kindCases: [KindCase] = [
    // Front matter: each listed title
    KindCase(title: "Cover", expected: .front),
    KindCase(title: "Title Page", expected: .front),
    KindCase(title: "Half Title", expected: .front),
    KindCase(title: "Copyright", expected: .front),
    KindCase(title: "Dedication", expected: .front),
    KindCase(title: "Contents", expected: .front),
    KindCase(title: "Table of Contents", expected: .front),
    KindCase(title: "Epigraph", expected: .front),
    KindCase(title: "Frontispiece", expected: .front),
    KindCase(title: "List of Illustrations", expected: .front),
    KindCase(title: "List of Figures", expected: .front),
    KindCase(title: "List of Tables", expected: .front),
    KindCase(title: "Front matter", expected: .front),

    // Front matter: case and punctuation variants
    KindCase(title: "CONTENTS", expected: .front),
    KindCase(title: "table of contents.", expected: .front),
    KindCase(title: "Half-Title", expected: .front),
    KindCase(title: "  COPYRIGHT  ", expected: .front),

    // Body by default: read aloud
    KindCase(title: "Foreword", expected: .body),
    KindCase(title: "Preface", expected: .body),
    KindCase(title: "Prologue", expected: .body),
    KindCase(title: "Introduction", expected: .body),
    KindCase(title: "Author's Note", expected: .body),
    KindCase(title: "Appendix A", expected: .body),
    KindCase(title: "Epilogue", expected: .body),
    KindCase(title: "Afterword", expected: .body),
    KindCase(title: "Conclusion", expected: .body),
    KindCase(title: "Chapter 1: The Beginning", expected: .body),
    KindCase(title: "Part Two", expected: .body),

    // Numbered chapters whose label is dropped: include them as body
    KindCase(title: "Chapter 3: Notes", expected: .body),
    KindCase(title: "12 Sources", expected: .body),
    KindCase(title: "Part Two: Credits", expected: .body),
    KindCase(title: "3. Index", expected: .body),

    // Back matter: each listed title
    KindCase(title: "Notes", expected: .back),
    KindCase(title: "Endnotes", expected: .back),
    KindCase(title: "Publishing details", expected: .back),
    KindCase(title: "End Notes", expected: .back),
    KindCase(title: "Notes and Sources", expected: .back),
    KindCase(title: "Notes on Sources", expected: .back),
    KindCase(title: "Index", expected: .back),
    KindCase(title: "Bibliography", expected: .back),
    KindCase(title: "References", expected: .back),
    KindCase(title: "Works Cited", expected: .back),
    KindCase(title: "Sources", expected: .back),
    KindCase(title: "Further Reading", expected: .back),
    KindCase(title: "Acknowledgments", expected: .back),
    KindCase(title: "Acknowledgements", expected: .back),
    KindCase(title: "About the Author", expected: .back),
    KindCase(title: "About the Authors", expected: .back),
    KindCase(title: "Also by", expected: .back),
    KindCase(title: "Also by Jane Doe", expected: .back),
    KindCase(title: "Other Books by Jane Doe", expected: .back),
    KindCase(title: "Glossary", expected: .back),
    KindCase(title: "Permissions", expected: .back),
    KindCase(title: "Credits", expected: .back),
    KindCase(title: "Colophon", expected: .back),

    // Back matter: prefix patterns
    KindCase(title: "Index of Names", expected: .back),
    KindCase(title: "Notes to Pages 12-40", expected: .back),
    KindCase(title: "Notes to the Text", expected: .back),

    // Back matter: case and punctuation variants
    KindCase(title: "NOTES", expected: .back),
    KindCase(title: "notes.", expected: .back),
    KindCase(title: "Acknowledgments:", expected: .back),
    KindCase(title: "“Works Cited”", expected: .back),
    KindCase(title: "Notes & Sources", expected: .back),
    KindCase(title: "About the Author.", expected: .back),
    KindCase(title: "ALSO BY JANE DOE", expected: .back),
    KindCase(title: "Index of Names.", expected: .back),
    KindCase(title: "Credits —", expected: .back),

    // Must stay body: substrings and partial matches
    KindCase(title: "A Note on Freedom", expected: .body),
    KindCase(title: "The Index Fund Chapter", expected: .body),
    KindCase(title: "Copyright and the Law", expected: .body),
    KindCase(title: "Notes Toward a Theory", expected: .body),
    KindCase(title: "Sources of Light", expected: .body),
    KindCase(title: "Credits Rolled Early", expected: .body),
    KindCase(title: "The Contents of the Box", expected: .body),
    KindCase(title: "Title Fight", expected: .body),
    KindCase(title: "Covers", expected: .body),
    KindCase(title: "Indexing the Past", expected: .body),
    KindCase(title: "Permissions Denied", expected: .body),
    KindCase(title: "Introduction to Notes", expected: .body),
    KindCase(title: "Also Known As", expected: .body),
    KindCase(title: "Dedication to the Work", expected: .body),
]

@Suite("KindClassifier")
fileprivate struct KindClassifierTests {
    @Test(arguments: kindCases)
    fileprivate func classifiesTitle(_ c: KindCase) {
        #expect(KindClassifier.kind(for: c.title) == c.expected)
    }

    @Test(arguments: [ChapterKind.front, .back])
    func frontAndBackAreExcludedByDefault(_ kind: ChapterKind) {
        #expect(KindClassifier.isExcludedByDefault(kind))
    }

    @Test func bodyIsIncludedByDefault() {
        #expect(!KindClassifier.isExcludedByDefault(.body))
    }
}
