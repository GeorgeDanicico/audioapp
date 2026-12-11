import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

struct LayoutProfilerTests {
    /// Two 3-line paragraphs separated by a 40 pt gap, plus optional header and page number.
    private func bodyPage(width: Double = 432, height: Double = 648, header: String? = nil,
                          headerX: Double? = nil, number: String? = nil) -> PageBuilder {
        var p = PageBuilder(width: width, height: height)
        if let header { p.header(header, x: headerX) }
        let next = p.paragraph(PageBuilder.filler(3), top: 100, pitch: 15)
        p.paragraph(PageBuilder.filler(3), top: next + 25, pitch: 15)
        if let number { p.pageNumber(number) }
        return p
    }

    @Test func profileStoresSortedHeadingKeys() {
        var first = bodyPage()
        first.heading("Zebra Chapter", y: 90)
        var second = bodyPage()
        second.heading("Another Heading", y: 90)
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: [first, second]))
        #expect(layout.headingKeys == ["another heading", "zebra chapter"])
    }

    @Test func headKeyNormalizes() {
        #expect(LayoutProfiler.headKey("  MEDITATIONS  ") == "meditations")
        #expect(LayoutProfiler.headKey("12 | Chapter  One, Part 2!") == "chapter one part")
        #expect(LayoutProfiler.headKey("- 12 -") == "")
        #expect(LayoutProfiler.headKey("") == "")
    }

    @Test func pitchIgnoresParagraphGaps() {
        let doc = DocumentBuilder.document(layoutPages: (0..<6).map { bodyPage(number: "\($0 + 1)") })
        let layout = LayoutProfiler().profile(doc)
        #expect(abs(layout.linePitch - 15) < 0.01)
        #expect(abs(layout.columnLeft - 72) < 0.01)
        #expect(abs(layout.columnWidth - 288) < 0.01)
        #expect(layout.pageCount == 6)
    }

    @Test func mixedPageSizesUseEachPagesHeightForZones() {
        var pages = (0..<4).map { _ in bodyPage(header: "RUNNING TITLE") }
        pages += (0..<4).map { _ in bodyPage(width: 360, height: 504, header: "RUNNING TITLE") }
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: pages))
        #expect(layout.runningHeadKeys == ["running title"])
        #expect(abs(layout.columnLeft - 72) < 0.01)
    }

    @Test func alternatingHeadersAreFoundEvenBelowHalf() {
        let pages = (0..<12).map { i in
            bodyPage(header: i % 2 == 0 ? "MEDITATIONS" : "MARCUS AURELIUS", number: "\(i + 1)")
        }
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: pages))
        // 6 of 12 pages each: found by the 3 pages and 25% rule. Page numbers give empty keys.
        #expect(layout.runningHeadKeys == ["marcus aurelius", "meditations"])
    }

    @Test func rareHeaderIsNotARunningHead() {
        var pages = (0..<12).map { _ in bodyPage(number: "1") }
        pages[0] = bodyPage(header: "PREFACE")
        pages[1] = bodyPage(header: "PREFACE")
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: pages))
        #expect(layout.runningHeadKeys.isEmpty)
    }

    @Test func bookWithoutHeadersHasNoKeys() {
        let pages = (0..<8).map { bodyPage(number: "\($0 + 1)") }
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: pages))
        #expect(layout.runningHeadKeys.isEmpty)
    }

    @Test func threePageDocumentDisablesRunningHeads() {
        let pages = (0..<3).map { _ in bodyPage(header: "SAME EVERY PAGE") }
        let layout = LayoutProfiler().profile(DocumentBuilder.document(layoutPages: pages))
        #expect(layout.runningHeadKeys.isEmpty)
        #expect(abs(layout.linePitch - 15) < 0.01)
    }

    @Test func noBoundsFallsBackToDefaults() {
        var doc = DocumentBuilder.document(layoutPages: (0..<5).map { _ in bodyPage(header: "TITLE") })
        for p in doc.pages.indices {
            for l in doc.pages[p].lines.indices { doc.pages[p].lines[l].bounds = nil }
        }
        let layout = LayoutProfiler().profile(doc)
        #expect(layout.columnLeft == 72)
        #expect(layout.columnWidth == 432 - 144)
        #expect(abs(layout.linePitch - 1.2 * doc.bodyFontSize) < 0.0001)
        #expect(layout.runningHeadKeys.isEmpty)
    }

    @Test func withOutlineFixtureFindsAlternatingHeaders() throws {
        let pdf = try #require(PDFDocument(url: Fixture.withOutline.url))
        let doc = LineExtractor().extract(pdf)
        let layout = LayoutProfiler().profile(doc)
        #expect(layout.runningHeadKeys.contains("meditations"))
        #expect(layout.runningHeadKeys.count >= 2)
        #expect(layout.linePitch > doc.bodyFontSize)
        #expect(layout.columnWidth > 100)
    }
}
