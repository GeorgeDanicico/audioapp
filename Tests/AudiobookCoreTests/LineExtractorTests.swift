import Testing
import Foundation
import CoreGraphics
import PDFKit
import AppKit
@testable import AudiobookCore

/// Serialized: PDFKit's first font lookup waits for the system font service, and the test run can hang when
/// every thread of the pool waits there at once.
@Suite(.serialized) struct LineExtractorTests {
    private func extract(_ f: Fixture) -> ExtractedDocument {
        LineExtractor().extract(PDFDocument(url: f.url)!)
    }

    @Test func bodyFontSizeOfEachFixture() {
        #expect(extract(.withOutline).bodyFontSize == 12)
        #expect(extract(.noOutline).bodyFontSize == 12)
        #expect(extract(.metadata).bodyFontSize == 12)
        #expect(LineExtractor.bodyFontSize(of: []) == 12)
    }

    @Test func pageCountsAndSizes() {
        let doc = extract(.withOutline)
        #expect(doc.pages.count == 10)
        #expect(doc.pages.map(\.pageIndex) == Array(0..<10))
        #expect(doc.pages[0].width == 612 && doc.pages[0].height == 792)
        #expect(extract(.noOutline).pages.count == 6)
    }

    @Test func noOutlineHeadings() throws {
        let p2 = extract(.noOutline).pages[2]
        let ch1 = try #require(p2.lines.first { $0.text == "CHAPTER 1" })
        #expect(ch1.fontSize == 24 && ch1.isBold && ch1.fontName == "Helvetica-Bold")
        let sub = try #require(p2.lines.first { $0.text == "What I Owe to Others" })
        #expect(sub.fontSize == 16 && sub.isBold)
        #expect(sub.lineIndex == ch1.lineIndex + 1)
        // Chapter 2 starts mid-page.
        let ch2 = try #require(p2.lines.first { $0.text == "CHAPTER 2" })
        #expect(ch2.fontSize == 24 && ch2.isBold)
        #expect(try #require(ch2.bounds).minY > 400)

        let title = extract(.noOutline).pages[0].lines[0]
        #expect(title.text == "MEDITATIONS" && title.fontSize == 38 && title.isBold)

        let body = p2.lines[3]
        #expect(body.fontSize == 12 && !body.isBold && body.fontName == "Times-Roman")
    }

    @Test func headersAndPageNumbersAreKeptWithBounds() throws {
        let doc = extract(.withOutline)
        let p4 = doc.pages[4]
        let header = p4.lines[0]
        #expect(header.text == "MEDITATIONS" && header.fontSize == 9 && !header.isBold)
        let hb = try #require(header.bounds)
        #expect(hb.maxY < p4.height * 0.1)

        let pageNo = try #require(p4.lines.last)
        #expect(pageNo.text == "5" && pageNo.fontSize == 10 && pageNo.removedFootnoteMarkers.isEmpty)
        let pb = try #require(pageNo.bounds)
        #expect(pb.minY > p4.height * 0.9)

        // Recto header on the next page, and a two-digit page number on the last page.
        #expect(doc.pages[5].lines[0].text == "Marcus Aurelius · George Long, translator")
        #expect(doc.pages[9].lines.last?.text == "10")

        // Every no-outline page except the title page has the running header on top.
        let no = extract(.noOutline)
        for p in no.pages.dropFirst() {
            #expect(p.lines.first?.text == "MEDITATIONS")
            #expect(p.lines.last?.text == "\(p.pageIndex + 1)")
        }
    }

    @Test func footnoteMarkerRemoved() throws {
        let p4 = extract(.withOutline).pages[4]
        let line = try #require(p4.lines.first { $0.rawText.contains("Epictetus1,") })
        #expect(line.removedFootnoteMarkers == ["1"])
        #expect(line.text.hasPrefix("mation from the discourses of Epictetus, which he lent me"))
        #expect(!line.text.contains("Epictetus1"))
        #expect(line.fontSize == 12)

        // The footnote itself starts with a digit: kept (start of line).
        let note = try #require(p4.lines.first { $0.text.hasPrefix("1 Epictetus, the Stoic") })
        #expect(note.fontSize == 8 && note.removedFootnoteMarkers.isEmpty)

        // Only one marker on the whole page; page number untouched.
        #expect(p4.lines.flatMap(\.removedFootnoteMarkers) == ["1"])
    }

    /// `[1]` in the line stands for a small run holding "1"; returns the line without the markers.
    private func withoutMarkers(_ marked: String) -> String {
        var text = "", rest = Substring(marked)
        while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") {
            text += rest[..<open]
            let run = String(rest[rest.index(after: open)..<close])
            rest = rest[rest.index(after: close)...]
            let digits = run.prefix { $0.isNumber }
            let isMarker = LineExtractor.isFootnoteMarker(run: run, before: text,
                                                          after: run.dropFirst(digits.count).first ?? rest.first)
            text += isMarker ? String(run.dropFirst(digits.count)) : run
        }
        return text + rest
    }

    @Test(arguments: [
        ("her[1] in", "her in"), ("languages[2] have", "languages have"), ("functions:[5]", "functions:"),
        ("UART[2] hardware", "UART hardware"), ("CRT[4] terminals", "CRT terminals"), ("we[11] held", "we held"),
        ("mud.”[6]", "mud.”"), ("in 1984.”[6]", "in 1984.”"), ("Epictetus[1], which", "Epictetus, which"),
        ("don’t[3] go", "don’t go"), ("(see below)[7]", "(see below)"), ("word[1, ]next", "word, next"),
        ("in 1929.[3] The", "in 1929. The"), ("in 1929.[12]", "in 1929."), ("1914–1918.[3] The", "1914–1918. The"),
    ])
    func footnoteMarkers(marked: String, expected: String) {
        #expect(withoutMarkers(marked) == expected)
    }

    @Test(arguments: [
        "HL[1]", "Gm[1]m[2]/r[2]", "D[3]:", "0b[11000000]", "A[42]", "CO[2]", "r[2]", "a/[2]", "19.[99]",
        "her[1]in", "word [1] next", "[1] Epictetus", "H[2]O", "x-[1]",
        "3.[5]", "3.[5] kg", "1024.[5] kg", "2100.[5] kg", "11929.[5] kg", "3.1929.[5] kg", "$1999.[99] each",
        "1929.[3], and", "1929,[3] and",
    ])
    func digitsThatAreNotMarkersStay(marked: String) {
        #expect(withoutMarkers(marked) == marked.filter { $0 != "[" && $0 != "]" })
    }

    @Test func digitsInARunWithOtherTextAreCode() {
        #expect(!LineExtractor.isFootnoteMarker(run: "User1", before: "User", after: " "))
        #expect(!LineExtractor.isFootnoteMarker(run: "op2", before: "uses op", after: ","))
        #expect(!LineExtractor.isFootnoteMarker(run: "op1", before: "uses only op", after: nil))
    }

    /// One line drawn from pieces of the given font sizes, as PDFKit reads it back.
    private func extractLine(_ pieces: [(String, CGFloat)]) throws -> LineRecord {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try #require(CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil))
        let text = NSMutableAttributedString()
        for (piece, size) in pieces {
            text.append(NSAttributedString(string: piece, attributes: [.font: NSFont(name: "Helvetica", size: size)!]))
        }
        ctx.beginPDFPage(nil)
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let page = try #require(PDFDocument(data: data as Data)?.page(at: 0))
        let lines = LineExtractor().extractPage(page, index: 0).lines
        #expect(lines.count == 1)
        return try #require(lines.first)
    }

    @Test func smallCodeKeepsItsDigitsAndMarkersGo() throws {
        let code = try extractLine([("User1", 9), (" of the system uses only ", 12), ("op1", 9)])
        #expect(code.text == "User1 of the system uses only op1")
        #expect(code.removedFootnoteMarkers.isEmpty)

        let mixed = try extractLine([("The languages", 12), ("2", 7), (" have ", 12), ("op2", 9), (", said the author", 12)])
        #expect(mixed.text == "The languages have op2, said the author")
        #expect(mixed.removedFootnoteMarkers == ["2"])
    }

    @Test func smallMarkAfterYearAndItsNoteAreCleaned() throws {
        let line = try extractLine([("It crashed in 1929.", 12), ("3", 7), (" The market fell.", 12)])
        #expect(line.removedFootnoteMarkers == ["3"])
        var page = PageBuilder()
        page.paragraph([line.text], top: 80, lastLineWidth: 200)
        page.paragraph(PageBuilder.filler(12), top: 120)
        page.footnotes(["3 See the appendix."])
        var doc = DocumentBuilder.document(layoutPages: [page])
        doc.pages[0].lines[0].removedFootnoteMarkers = line.removedFootnoteMarkers
        let out = TextCleaner.clean(document: doc, range: ChapterRange(
            chapterID: UUID(), start: TextPosition(pageIndex: 0, lineIndex: 0),
            end: TextPosition(pageIndex: 1, lineIndex: 0), headingLines: 0), language: "en")
        #expect(out.paragraphs.first?.sentences.map(\.text) == ["It crashed in 1929.", "The market fell."])
        #expect(out.removed.map(\.text) == ["3 See the appendix."])
    }

    @Test func documentsCarryTheExtractorVersion() {
        #expect(extract(.metadata).extractorVersion == LineExtractor.version)
    }

    /// Saved renders and positions depend on both, so a change here orphans users' audio.
    @Test(arguments: [
        (Fixture.withOutline, [3, 5, 9, 14, 33, 15, 24, 14, 8, 10],
         "26F8F5F9 3A4233B8 AD2FE8B7 E0AA7421 1C318E61 D37FC5D8 4A94D895 40966BB2 EAFCEA6C"),
        (.noOutline, [2, 14, 31, 19, 29, 9], "2B8D96EC"),
        (.metadata, [2], "434B4063"),
        (.tocOffset, [2, 4, 5, 7, 7, 1, 14, 33, 20, 30, 33, 16, 30, 10, 10],
         "0796AA29 D37FC5D8 3D7014FC F5A2A798 CA1C65FE DB06D11B C6CF69FD 348FA456 B5AFCAA7 5AB60FD2"),
        (.cleanup, [2, 6, 4, 11, 11, 5, 17, 14, 17, 28, 10], "6215A0CD"),
    ])
    func lineCountsAndChapterIDsArePinned(fixture: Fixture, lineCounts: [Int], ids: String) throws {
        let doc = extract(fixture)
        #expect(doc.pages.map(\.lines.count) == lineCounts)
        let bookID = try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        let found = ChapterDetector.default.detect(doc).chapterIDs(bookID: bookID)
        #expect(found.map { String($0.uuidString.prefix(8)) } == ids.split(separator: " ").map(String.init))
    }

    @Test func textIsNotNormalized() throws {
        // Ligature U+FB03 "ffi" is left alone; hyphen at line end is kept.
        let doc = extract(.withOutline)
        #expect(doc.pages[3].lines.contains { $0.text.contains("o\u{FB03}ce") })
        #expect(doc.pages[4].lines.contains { $0.text == "myself with infor-" })
    }

    @Test func readingOrderTopToBottom() {
        for f in [Fixture.withOutline, .noOutline, .metadata] {
            for p in extract(f).pages {
                #expect(p.lines.map(\.lineIndex) == Array(0..<p.lines.count))
                let ys = p.lines.compactMap { $0.bounds?.minY }
                #expect(ys.count == p.lines.count)
                #expect(ys == ys.sorted())
                #expect(p.lines.allSatisfy { $0.pageIndex == p.pageIndex })
            }
        }
    }

    @Test func rangesPointAtLineText() {
        for f in [Fixture.withOutline, .noOutline, .metadata] {
            for p in extract(f).pages {
                let ns = p.text as NSString
                for l in p.lines {
                    let s = ns.substring(with: NSRange(location: l.rangeLocation, length: l.rangeLength))
                    #expect(s == l.rawText)
                    #expect(!l.text.isEmpty)
                    if l.removedFootnoteMarkers.isEmpty {
                        #expect(l.text == l.rawText.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
    }

    // MARK: reading-order sort on synthetic lines

    private func line(_ t: String, x: Double, y: Double, h: Double = 12, bounds: Bool = true) -> LineRecord {
        LineRecord(pageIndex: 0, lineIndex: 0, rangeLocation: 0, rangeLength: t.utf16.count,
                   rawText: t, text: t, fontSize: 12, isBold: false,
                   bounds: bounds ? CGRect(x: x, y: y, width: 50, height: h) : nil)
    }

    @Test func readingOrderSortsRowsAndColumns() {
        // PDFKit order: page number first, then body; two items on one row drawn right-first.
        let input = [
            line("7", x: 300, y: 750),
            line("right", x: 300, y: 101),
            line("left", x: 86, y: 100),
            line("second", x: 86, y: 120),
            line("header", x: 200, y: 40),
        ]
        let out = LineExtractor.readingOrder(input).map(\.text)
        #expect(out == ["header", "left", "right", "second", "7"])
    }

    @Test func readingOrderKeepsPDFKitOrderWhenBoundsMissing() {
        let input = [
            line("b", x: 0, y: 500),
            line("a", x: 0, y: 100),
            line("c", x: 0, y: 0, bounds: false),
        ]
        #expect(LineExtractor.readingOrder(input).map(\.text) == ["b", "a", "c"])
    }

    // MARK: speed

    @Test func speedOn300Pages() throws {
        let src = PDFDocument(url: Fixture.withOutline.url)!
        let big = PDFDocument()
        var i = 0
        while big.pageCount < 300 {
            let page = try #require(src.page(at: i % src.pageCount)?.copy() as? PDFPage)
            big.insert(page, at: big.pageCount)
            i += 1
        }
        #expect(big.pageCount == 300)
        let clock = ContinuousClock()
        var result: ExtractedDocument?
        let elapsed = clock.measure { result = LineExtractor().extract(big) }
        print("LineExtractor: 300 pages in \(elapsed)")
        #expect(result?.pages.count == 300)
        #expect(result?.bodyFontSize == 12)
        #expect(elapsed < .seconds(30))
    }
}
