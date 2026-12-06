import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import AudiobookCore

@Suite struct MetadataExtractorTests {
    let ex = MetadataExtractor()
    let body = 10.0

    func line(_ text: String, size: Double = 10, page: Int = 0, idx: Int = 0) -> LineRecord {
        LineRecord(pageIndex: page, lineIndex: idx, rangeLocation: 0, rangeLength: text.utf16.count,
                   rawText: text, text: text, fontSize: size, isBold: false,
                   bounds: CGRect(x: 50, y: 100 + Double(idx) * 20, width: 300, height: size))
    }

    func page(_ i: Int, _ lines: [(String, Double)]) -> PageText {
        PageText(pageIndex: i, width: 600, height: 800, text: lines.map { $0.0 }.joined(separator: "\n"),
                 lines: lines.enumerated().map { line($1.0, size: $1.1, page: i, idx: $0) })
    }

    func run(title: String? = nil, author: String? = nil, pages: [PageText] = [],
             file: String = "book.pdf") -> BookMetadata {
        ex.extract(infoTitle: title, infoAuthor: author, firstPages: pages, bodyFontSize: body, fileName: file)
    }

    @Test func junkTitlesAreRejected() {
        for s in ["", "   ", "Untitled", "untitled", "Title", "Document1", "document12",
                  "Microsoft Word - ch1_final.docx", "chapter1.doc", "book.PDF", "layout.indd",
                  "x", "1", "my_book_final", "notes.txt", "a.epub"] {
            #expect(ex.isJunkTitle(s), "should be junk: \(s)")
        }
    }

    @Test func goodTitlesAreAccepted() {
        for s in ["Thinking, Fast and Slow", "Sapiens: A Brief History of Humankind", "Fahrenheit 451",
                  "Don't Make Me Think", "The 7 Habits of Highly Effective People", "Of Mice and Men",
                  "Why We Sleep: Unlocking the Power of Sleep and Dreams", "Dr. Jekyll and Mr. Hyde", "It"] {
            #expect(!ex.isJunkTitle(s), "should be fine: \(s)")
        }
    }

    @Test func junkAuthorsAreRejected() {
        for s in ["", "admin", "Administrator", "USER", "Owner", "Unknown", "a@b.com", "john.smith@example.org",
                  "X", "Adobe InDesign", "Adobe Acrobat 9", "Microsoft Office User", "Calibre", "Quark", "LaTeX",
                  "pdfTeX-1.40", "Microsoft Word"] {
            #expect(ex.isJunkAuthor(s), "should be junk: \(s)")
        }
    }

    @Test func goodAuthorsAreAccepted() {
        for s in ["Morgan Housel", "Daniel Kahneman", "Ursula K. Le Guin", "Flannery O'Connor",
                  "Jean-Paul Sartre", "J. R. R. Tolkien", "Wordsworth", "Daniel Kahneman and Amos Tversky"] {
            #expect(!ex.isJunkAuthor(s), "should be fine: \(s)")
        }
    }

    @Test func infoValuesWinWhenGood() {
        let p = page(0, [("Big Title", 24), ("by Someone Else", 12)])
        let m = run(title: "The Real Title", author: "Real Author", pages: [p])
        #expect(m.title == "The Real Title" && m.titleSource == .pdfInfo)
        #expect(m.author == "Real Author" && m.authorSource == .pdfInfo)
        #expect(m.isbn == nil)
    }

    @Test func titlePageFallbackWhenInfoIsJunk() {
        let p = page(0, [("Small text", 10), ("The Great Book", 28), ("Some other line", 14)])
        let m = run(title: "Microsoft Word - x.docx", author: "admin", pages: [p], file: "zzz.pdf")
        #expect(m.title == "The Great Book" && m.titleSource == .titlePage)
        #expect(m.authorSource == .none && m.author == nil)
    }

    @Test func multiLineTitleIsMerged() {
        let p = page(0, [("THE ART OF", 30), ("WAR AND PEACE", 30), ("Leo Tolstoy", 16), ("text", 10)])
        let m = run(pages: [p])
        #expect(m.title == "The Art of War and Peace")
        #expect(m.titleSource == .titlePage)
    }

    @Test func largestFontWinsAndEarliestPageBreaksTies() {
        let p0 = page(0, [("Publisher Logo Text", 16), ("Real Title", 30)])
        let p1 = page(1, [("Other Heading", 30)])
        #expect(run(pages: [p0, p1]).title == "Real Title")
        let q0 = page(0, [("First Page Heading", 20)])
        let q1 = page(1, [("Second Page Heading", 20)])
        #expect(run(pages: [q1, q0]).title == "First Page Heading")
    }

    @Test func titleNeedsSizeAndLetters() {
        let p = page(0, [("12", 40), ("Body-ish heading", 12)])
        let m = run(pages: [p], file: "my_cool_book.pdf")
        #expect(m.titleSource == .fileName)
        #expect(m.title == "my cool book")
    }

    @Test func onlyFirstThreePagesAreSearched() {
        let pages = [page(0, [("x", 10)]), page(1, [("y", 10)]), page(2, [("z", 10)]),
                     page(3, [("Late Title", 40)])]
        #expect(run(pages: pages, file: "f.pdf").titleSource == .fileName)
    }

    @Test func byLineAuthor() {
        let p = page(0, [("My Book", 30), ("something", 10), ("BY  Morgan   Housel", 12)])
        let m = run(author: "", pages: [p])
        #expect(m.author == "Morgan Housel" && m.authorSource == .titlePage)
        let p2 = page(1, [("by Jane Austen", 12)])
        #expect(run(pages: [page(0, [("T Title", 30)]), p2]).author == "Jane Austen")
    }

    @Test func nameBelowTitle() {
        let p = page(0, [("Deep Work", 30), ("Rules for Focused Success", 14), ("Cal Newport", 14)])
        let m = run(pages: [p])
        #expect(m.title == "Deep Work")
        // "Rules for Focused Success" has a lowercase word, so only the real name matches.
        #expect(m.author == "Cal Newport" && m.authorSource == .titlePage)
    }

    @Test func nameBelowTitleOnlyWithinThreeLines() {
        let p = page(0, [("Deep Work", 30), ("a", 10), ("b", 10), ("c", 10), ("Cal Newport", 14)])
        #expect(run(pages: [p]).author == nil)
    }

    @Test func allCapsNamesBecomeNameCase() {
        let p = page(0, [("THE PSYCHOLOGY OF MONEY", 30), ("MORGAN HOUSEL", 14)])
        let m = run(pages: [p])
        #expect(m.title == "The Psychology of Money")
        #expect(m.author == "Morgan Housel")
        let q = page(0, [("X Book", 30), ("BY FLANNERY O'CONNOR", 12)])
        #expect(run(pages: [q]).author == "Flannery O'Connor")
        #expect(run(title: "DUNE").title == "Dune")
    }

    @Test func notNameLikeLinesAreIgnored() {
        let p = page(0, [("Title Here", 30), ("First Edition 2020", 12), ("lowercase words here", 12)])
        #expect(run(pages: [p]).author == nil)
    }

    @Test func fileNameTidying() {
        #expect(run(file: "Atomic_Habits-James.Clear (z-lib.org).pdf").title == "Atomic Habits James Clear")
        #expect(run(file: "Deep   Work [ebook].pdf").title == "Deep Work")
        #expect(run(file: "THE_ALCHEMIST.pdf").title == "The Alchemist")
        let m = run(file: "Dune (Frank Herbert).pdf")
        #expect(m.title == "Dune (Frank Herbert)" && m.titleSource == .fileName)
        #expect(run(file: ".pdf").titleSource == .none)
    }

    @Test func metadataFixtureThroughConvenience() throws {
        let url = Fixture.metadata.url
        let doc = try #require(PDFDocument(url: url))
        let extracted = ExtractedDocument(pages: [], bodyFontSize: 11)
        let m = ex.extract(from: doc, extracted: extracted, fileURL: url)
        let attrs = doc.documentAttributes
        let t = attrs?[PDFDocumentAttribute.titleAttribute] as? String
        let a = attrs?[PDFDocumentAttribute.authorAttribute] as? String
        #expect(t != nil && a != nil)
        #expect(m.title == t && m.titleSource == .pdfInfo)
        #expect(m.author == a && m.authorSource == .pdfInfo)
    }

    @Test func fixtureFallsBackToFileNameWhenNoInfo() throws {
        // Document with no Info title: build an empty PDFDocument.
        let doc = PDFDocument()
        let m = ex.extract(from: doc, extracted: ExtractedDocument(pages: [], bodyFontSize: 11),
                           fileURL: URL(fileURLWithPath: "/tmp/Some_Book.pdf"))
        #expect(m.title == "Some Book" && m.titleSource == .fileName)
    }
}

@Test func digitOnlyTitleIsKept() {
    let m = MetadataExtractor()
    #expect(!m.isJunkTitle("1984"))
    #expect(m.isJunkTitle("7"))
}

@Test func titleCaseSubtitleIsNotAnAuthor() {
    let lines = [
        LineRecord(pageIndex: 0, lineIndex: 0, rangeLocation: 0, rangeLength: 9, rawText: "Deep Work", text: "Deep Work",
                   fontSize: 36, isBold: true, bounds: CGRect(x: 100, y: 200, width: 300, height: 40)),
        LineRecord(pageIndex: 0, lineIndex: 1, rangeLocation: 10, rangeLength: 15, rawText: "Rules For Focus", text: "Rules For Focus",
                   fontSize: 18, isBold: false, bounds: CGRect(x: 100, y: 260, width: 200, height: 20)),
    ]
    let page = PageText(pageIndex: 0, width: 612, height: 792, text: "Deep Work\nRules For Focus", lines: lines)
    let meta = MetadataExtractor().extract(infoTitle: nil, infoAuthor: nil, firstPages: [page], bodyFontSize: 12, fileName: "x.pdf")
    #expect(meta.title == "Deep Work")
    #expect(meta.author == nil)
}
