import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

/// Validates toc-offset.pdf and toc-offset.expected.json against the real LineExtractor.
/// This tests the fixture, not chapter detection.
@Suite struct TocOffsetFixtureTests {
    struct Expected {
        struct Section {
            var title: String, kind: ChapterKind, start: TextPosition, headingLines: Int, headingText: [String]
            var printedPage: Int?
        }
        var tocPages: [Int], pageOffset: Int, pageCount: Int, sections: [Section]
    }

    private func loadExpected() throws -> Expected {
        let url = try #require(Fixture.tocOffset.expectedJSONURL)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let secs = try #require(root["sections"] as? [[String: Any]])
        let sections: [Expected.Section] = try secs.map { s in
            let st = try #require(s["start"] as? [String: Int])
            return .init(title: s["title"] as! String, kind: ChapterKind(rawValue: s["kind"] as! String)!,
                         start: TextPosition(pageIndex: st["pageIndex"]!, lineIndex: st["lineIndex"]!),
                         headingLines: s["headingLines"] as! Int, headingText: s["headingText"] as! [String],
                         printedPage: s["printedPage"] as? Int)
        }
        return Expected(tocPages: root["tocPages"] as! [Int], pageOffset: root["pageOffset"] as! Int,
                        pageCount: root["pageCount"] as! Int, sections: sections)
    }

    private func extract() throws -> (PDFDocument, ExtractedDocument) {
        let pdf = try #require(PDFDocument(url: Fixture.tocOffset.url))
        return (pdf, LineExtractor().extract(pdf))
    }

    @Test func hasNoOutlineAndExpectedPageCount() throws {
        let exp = try loadExpected()
        let (pdf, doc) = try extract()
        #expect(pdf.outlineRoot == nil || pdf.outlineRoot?.numberOfChildren == 0)
        #expect(doc.pages.count == exp.pageCount)
        #expect(doc.bodyFontSize == 12)
    }

    @Test func expectedStartsPointAtTheHeadingLines() throws {
        let exp = try loadExpected()
        let (_, doc) = try extract()
        #expect(exp.sections.count == 10)
        #expect(exp.sections.first?.title == "Front matter" && exp.sections.first?.kind == .front)
        var previous: TextPosition?
        for s in exp.sections {
            if let previous { #expect(s.start > previous, "sections out of order at \(s.title)") }
            previous = s.start
            let page = doc.pages[s.start.pageIndex]
            #expect(s.start.lineIndex < page.lines.count)
            #expect(s.headingText.count == s.headingLines)
            // Heading lines are consecutive lines starting at the expected position.
            for (k, text) in s.headingText.enumerated() {
                #expect(page.lines[s.start.lineIndex + k].text == text, "\(s.title): line \(k)")
            }
            // The section's printed page agrees with the offset.
            if let printed = s.printedPage { #expect(s.start.pageIndex - exp.pageOffset == printed) }
        }
        #expect(exp.pageOffset == 5)
        // Printed page 1 is the 7th page (pageIndex 6): the Introduction.
        #expect(exp.sections[1].start.pageIndex == 6 && exp.sections[1].printedPage == 1)
        #expect(exp.sections.map(\.kind) == [.front] + Array(repeating: .body, count: 7) + [.back, .back])
        // Chapter 3 is a split heading; chapters 2 and 5 start mid-page (not on line 0/1 of their page).
        let byTitle = Dictionary(uniqueKeysWithValues: exp.sections.map { ($0.title, $0) })
        #expect(byTitle["Chapter 3: On the Shortness of Life"]?.headingLines == 2)
        #expect(try #require(byTitle["Chapter 2: The Morning Resolve"]).start.lineIndex > 10)
        #expect(try #require(byTitle["Chapter 5: Of the Common Nature"]).start.lineIndex > 10)
    }

    @Test func contentsPagesAndDotLeaders() throws {
        let exp = try loadExpected()
        let (_, doc) = try extract()
        #expect(exp.tocPages == [3, 4])
        for p in exp.tocPages {
            #expect(doc.pages[p].lines.contains { $0.text.hasPrefix("Contents") })
        }
        let lines = exp.tocPages.flatMap { doc.pages[$0].lines.map(\.text) }
        #expect(lines.contains { $0.hasPrefix("Chapter 1: What I Owe to Others ...") && $0.hasSuffix(" 2") })
        #expect(lines.contains { $0.hasPrefix("Chapter 3: On the Shortness of Life ...") })
        // Wrapped title: first half has no page number, the second half has one.
        #expect(lines.contains { $0 == "Chapter 6: The Inner Citadel" })
        #expect(lines.contains { $0.hasPrefix("of the Mind ...") })
        #expect(doc.pages[0].lines.contains { $0.text == "A SMALL BOOK OF DUTY" })
    }

    @Test func runningHeadersAndPageNumbers() throws {
        let exp = try loadExpected()
        let (_, doc) = try extract()
        let headers = ["Introduction", "What I Owe to Others", "The Morning Resolve", "On the Shortness of Life",
                       "The Ruling Faculty", "Of the Common Nature", "The Inner Citadel of the Mind", "Notes", "Index"]
        // Every body page (6...) has a header-zone line first and its printed number last.
        for p in 6..<doc.pages.count {
            let page = doc.pages[p]
            let first = try #require(page.lines.first), last = try #require(page.lines.last)
            #expect(headers.contains(first.text), "page \(p) header: \(first.text)")
            #expect(try #require(first.bounds).maxY < page.height * 0.1)
            #expect(last.text == "\(p - exp.pageOffset)")
            #expect(try #require(last.bounds).minY > page.height * 0.9)
        }
        // The header on a chapter's first page repeats the chapter title (Chapter 1 page: "What I Owe to Others").
        #expect(doc.pages[7].lines[0].text == "What I Owe to Others")
        #expect(doc.pages[7].lines[1].text == "Chapter 1: What I Owe to Others")
        // Headings are larger and bold; body text is regular.
        let ch3 = doc.pages[9].lines
        #expect(ch3[1].text == "CHAPTER 3" && ch3[1].fontSize == 24 && ch3[1].isBold)
        #expect(ch3[2].text == "On the Shortness of Life" && ch3[2].fontSize == 16 && ch3[2].isBold)
        #expect(ch3[3].fontSize == 12 && !ch3[3].isBold)
    }
}
