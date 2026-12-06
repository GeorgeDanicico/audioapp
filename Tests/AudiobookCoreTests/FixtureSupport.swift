import Foundation

/// Synthetic test PDFs (generated in the Phase 0 spike, see Spikes/PDFSpike/RESULTS.md):
/// - with-outline.pdf: 10 pages, nested outline, alternating running headers, footnotes, ligatures
/// - no-outline.pdf: 6 pages, "CHAPTER n" headings, chapters starting mid-page, hyphenation
/// - toc-offset.pdf: 15 pages, printed contents, printed page = pageIndex - 5, running headers, mid-page and split
///   headings, Notes + Index; toc-offset.expected.json lists its expected sections (generator: Spikes/PDFSpike MakeFixtures)
/// - cleanup.pdf: 11 pages for the text-cleanup tests: chapter 1 = pages 3-5, chapter 2 = pages 6-10, running heads,
///   three page-number styles, a footnote, hyphenation cases, ligature code points, mixed paragraph marking;
///   cleanup.expected.txt is chapter 2 as it should be spoken, cleanup.expected.json locates it
/// - metadata.pdf: 1 page with Title/Author in the PDF's Info dictionary
enum Fixture: String {
    case withOutline = "with-outline"
    case noOutline = "no-outline"
    case metadata = "metadata"
    case tocOffset = "toc-offset"
    case cleanup = "cleanup"

    var url: URL {
        Bundle.module.url(forResource: rawValue, withExtension: "pdf", subdirectory: "Fixtures")!
    }
}

extension Fixture {
    /// The `<name>.expected.json` next to the PDF, when the fixture has one.
    var expectedJSONURL: URL? {
        Bundle.module.url(forResource: rawValue + ".expected", withExtension: "json", subdirectory: "Fixtures")
    }
}

extension Fixture {
    /// The `<name>.expected.txt` next to the PDF, when the fixture has one.
    var expectedTextURL: URL? {
        Bundle.module.url(forResource: rawValue + ".expected", withExtension: "txt", subdirectory: "Fixtures")
    }
}
