import Foundation

/// Decides whether a chapter is front matter, body or back matter by its title.
///
/// Matching runs on `TitleNormalizer.normalize(_:)` output, so case, punctuation, accents and
/// a leading "Chapter 3" or "12." label do not matter. A title is front or back only when its
/// whole normalized form is in a known list, or starts with one of a few explicit prefixes.
/// Nothing is matched by substring: "A Note on Freedom", "The Index Fund Chapter" and
/// "Copyright and the Law" all stay body.
///
/// Everything else is body, including foreword, preface, prologue, introduction, author's note,
/// appendix, epilogue, afterword and conclusion (read aloud in most audiobooks). When unsure,
/// the title is body.
///
/// Front and back kinds are excluded by default (see `isExcludedByDefault(_:)`). `DetectedChapter`
/// has no inclusion field, so that default is applied by the caller, not stored here.
enum KindClassifier {
    static func kind(for title: String) -> ChapterKind {
        // A numbered title ("Chapter 3: Notes", "3. Index") is a chapter, not matter: include it.
        if TitleNormalizer.hasLeadingLabel(title) { return .body }
        let key = TitleNormalizer.normalize(title)
        if frontTitles.contains(key) { return .front }
        if backTitles.contains(key) || backPrefixes.contains(where: { key.hasPrefix($0) }) {
            return .back
        }
        return .body
    }

    /// Front and back matter start excluded from the audiobook; body starts included.
    static func isExcludedByDefault(_ kind: ChapterKind) -> Bool {
        kind != .body
    }

    /// Whole normalized titles that mark front matter. "Front matter" is the label RangeBuilder
    /// gives the section before the first chapter.
    private static let frontTitles: Set<String> = [
        "front matter",
        "cover", "cover page",
        "title", "title page", "half title", "half title page",
        "copyright", "copyright page",
        "dedication",
        "contents", "table of contents",
        "epigraph",
        "frontispiece",
        "list of illustrations", "list of figures", "list of tables", "list of maps",
    ]

    /// Whole normalized titles that mark back matter.
    private static let backTitles: Set<String> = [
        "notes", "endnotes", "end notes", "notes and sources", "notes on sources",
        "index",
        "bibliography",
        "references",
        "works cited",
        "sources",
        "further reading",
        "acknowledgements", "acknowledgments", "acknowledgement", "acknowledgment",
        "about the author", "about the authors",
        "also by", "other books by",
        "glossary",
        "permissions",
        "credits",
        "colophon",
        "publishing details", "publication details",
    ]

    /// Normalized prefixes that mark back matter. Each ends at a word boundary so that, for example,
    /// "also by " cannot match inside another word.
    private static let backPrefixes: [String] = [
        "also by ",
        "other books by ",
        "index of ",
        "notes to ",
    ]
}
