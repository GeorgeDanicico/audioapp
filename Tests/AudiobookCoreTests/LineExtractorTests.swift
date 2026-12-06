import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import AudiobookCore

@Suite struct LineExtractorTests {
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
