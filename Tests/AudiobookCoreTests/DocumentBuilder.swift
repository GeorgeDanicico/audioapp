import Foundation
import CoreGraphics
@testable import AudiobookCore

/// One line of a test page. A plain string literal is a body-size, regular-weight line:
///
///     let line: Line = "Chapter 1 ..... 7"
///     Line("Chapter 1").heading(size: 18).bold.at(y: 120)
struct Line: ExpressibleByStringLiteral, Sendable {
    var text: String
    /// Font size in points. Nil means the builder's body size.
    var fontSize: Double?
    var isBold = false
    /// Top edge in points, origin at the top-left of the page (y grows down, as in `LineRecord.bounds`).
    /// Nil means the next position in the normal top-to-bottom flow.
    var top: Double?
    /// Left offset from the text margin, in points.
    var indent: Double = 0
    /// Absolute left edge in points. Only used by layout pages (`PageBuilder`); nil means the margin plus `indent`.
    var x: Double?
    /// Absolute width in points. Only used by layout pages; nil means the column width.
    var width: Double?

    init(_ text: String) {
        self.text = text
    }

    init(stringLiteral value: String) {
        self.init(value)
    }

    func heading(size: Double) -> Line {
        var line = self
        line.fontSize = size
        return line
    }

    var bold: Line {
        var line = self
        line.isBold = true
        return line
    }

    func at(y: Double) -> Line {
        var line = self
        line.top = y
        return line
    }

    func indented(by points: Double) -> Line {
        var line = self
        line.indent = points
        return line
    }
}

/// A page with explicitly positioned lines, for layout-based tests (headers, page numbers, columns,
/// footnotes). Build it with the helpers below and pass the pages to `DocumentBuilder.document(layoutPages:)`:
///
///     var page = PageBuilder()                       // 432 x 648 pt, 72 pt side margins
///     page.header("BOOK TITLE")                      // top zone, 9 pt
///     page.paragraph(PageBuilder.filler(8), top: 100, firstLineIndent: 18)
///     page.footnotes(["1 A note."])                  // 7.5 pt block near the bottom
///     page.pageNumber("12")                          // centered in the bottom zone
///     let doc = DocumentBuilder.document(layoutPages: [page])
///
/// All coordinates are points from the top-left of the page (y grows down). Helpers that take no `x`
/// place the text in the column: left edge `sideMargin`, width `width - 2 * sideMargin`.
/// Methods are mutating, so calls read top to bottom; the order of calls does not matter for the
/// result, because lines are numbered by position.
struct PageBuilder: Sendable {
    /// Default page size: a 6 x 9 inch book.
    static let defaultWidth = 432.0
    static let defaultHeight = 648.0

    var width: Double
    var height: Double
    /// Positioned lines in the order they were added. Every line has `top` set.
    var lines: [Line] = []

    init(width: Double = PageBuilder.defaultWidth, height: Double = PageBuilder.defaultHeight) {
        self.width = width
        self.height = height
    }

    /// Left edge of the text column.
    var columnX: Double { DocumentBuilder.sideMargin }
    /// Width of the text column.
    var columnWidth: Double { width - 2 * DocumentBuilder.sideMargin }

    /// `count` placeholder body lines ("Body line 1", "Body line 2", ...), for paragraph helpers.
    static func filler(_ count: Int) -> [String] {
        (0..<max(count, 0)).map { "Body line \($0 + 1)" }
    }

    /// One positioned line. Nil `x` / `width` use the column; nil `size` uses the body size.
    mutating func line(_ text: String, y: Double, x: Double? = nil, width: Double? = nil,
                       size: Double? = nil, bold: Bool = false) {
        var item = Line(text)
        item.top = y
        item.x = x ?? columnX
        item.width = width ?? columnWidth
        item.fontSize = size
        item.isBold = bold
        lines.append(item)
    }

    /// A body paragraph: one line per entry in `texts`, each `pitch` points below the previous one, starting
    /// at `top`. `firstLineIndent` moves the first line right (its width shrinks so the right edge stays put).
    /// `lastLineWidth` makes the last line short, as at the end of a paragraph.
    /// Returns the top edge the next line would have (last top + pitch).
    @discardableResult
    mutating func paragraph(_ texts: [String], top: Double, pitch: Double = 15, x: Double? = nil,
                            width: Double? = nil, size: Double? = nil,
                            firstLineIndent: Double = 0, lastLineWidth: Double? = nil) -> Double {
        let left = x ?? columnX
        let fullWidth = width ?? columnWidth
        for (index, text) in texts.enumerated() {
            let indent = index == 0 ? firstLineIndent : 0
            var lineWidth = fullWidth
            if index == texts.count - 1, let lastLineWidth {
                lineWidth = lastLineWidth
            }
            line(text, y: top + Double(index) * pitch, x: left + indent, width: lineWidth - indent, size: size)
        }
        return top + Double(texts.count) * pitch
    }

    /// A running header in the top zone: top edge 30 pt, 9 pt type, column width. Pass `x` for a right-hand page.
    mutating func header(_ text: String, y: Double = 30, x: Double? = nil, width: Double? = nil, size: Double = 9) {
        line(text, y: y, x: x, width: width, size: size)
    }

    /// A page number centered in the bottom zone: top edge `height - 40` by default, body size.
    mutating func pageNumber(_ text: String, y: Double? = nil) {
        centered(text, y: y ?? height - 40)
    }

    /// A line centered on the page. There are no font metrics, so its width is estimated as 0.5 x size per character.
    mutating func centered(_ text: String, y: Double, size: Double? = nil, bold: Bool = false) {
        let fontSize = size ?? DocumentBuilder.bodyFontSize
        let boxWidth = Double(text.count) * fontSize * 0.5
        line(text, y: y, x: (width - boxWidth) / 2, width: boxWidth, size: size, bold: bold)
    }

    /// A bold heading at `y`, 16 pt by default.
    mutating func heading(_ text: String, y: Double, size: Double = 16) {
        line(text, y: y, size: size, bold: true)
    }

    /// A footnote block in 7.5 pt type, one line every 10 pt. By default the block ends about 70 pt above the
    /// page bottom, below the body text. Pass `top` to place the first line yourself.
    mutating func footnotes(_ texts: [String], top: Double? = nil, size: Double = 7.5, pitch: Double = 10) {
        let start = top ?? (height - 70 - Double(texts.count) * pitch)
        paragraph(texts, top: start, pitch: pitch, size: size)
    }
}

/// Builds an `ExtractedDocument` from plain strings, so detection tests need no PDF.
///
/// Defaults: 600 x 800 pages, body size 11, regular weight. Lines flow top to bottom from a
/// 72 pt top margin with a line height of 1.2 x font size plus 0.4 x font size of gap. A line
/// larger than body size gets an extra 22 pt above it when it is not the first line of the
/// page, so headings look like they do in real books. Explicit `.at(y:)` positions are used
/// as given, and the flow continues below them. Lines are not clipped to the page.
///
/// For positioned layouts use `document(layoutPages:)` with `PageBuilder` instead. Its lines are
/// numbered in reading order (top to bottom, then left to right) and are never flowed.
///
/// `bodyFontSize` is computed by the same `LineExtractor.bodyFontSize(of:)` that ingest uses.
enum DocumentBuilder {
    static let bodyFontSize = 11.0
    static let topMargin = 72.0
    static let sideMargin = 72.0
    static let lineHeightFactor = 1.2
    static let gapFactor = 0.4
    static let headingGapAbove = 22.0

    static func document(pages: [[Line]], pageWidth: Double = 600, pageHeight: Double = 800) -> ExtractedDocument {
        let pageTexts = pages.enumerated().map { index, lines in
            page(index: index, lines: lines, width: pageWidth, height: pageHeight)
        }
        return ExtractedDocument(pages: pageTexts, bodyFontSize: LineExtractor.bodyFontSize(of: pageTexts))
    }

    /// Builds a document from positioned pages. Each page's size comes from the page itself.
    static func document(layoutPages: [PageBuilder]) -> ExtractedDocument {
        let pageTexts = layoutPages.enumerated().map { index, page in
            layoutPage(index: index, page: page)
        }
        return ExtractedDocument(pages: pageTexts, bodyFontSize: LineExtractor.bodyFontSize(of: pageTexts))
    }

    private static func page(index: Int, lines: [Line], width: Double, height: Double) -> PageText {
        var placed: [(line: Line, bounds: CGRect)] = []
        var cursor = topMargin
        for (lineIndex, line) in lines.enumerated() {
            let size = line.fontSize ?? bodyFontSize
            let lineHeight = size * lineHeightFactor
            var top = line.top ?? cursor
            if line.top == nil, size > bodyFontSize, lineIndex > 0 {
                top += headingGapAbove
            }
            let left = line.x ?? (sideMargin + line.indent)
            let lineWidth = line.width ?? (width - 2 * sideMargin - line.indent)
            placed.append((line, CGRect(x: left, y: top, width: lineWidth, height: lineHeight)))
            cursor = top + lineHeight + size * gapFactor
        }
        return pageText(index: index, width: width, height: height, placed: placed)
    }

    private static func layoutPage(index: Int, page: PageBuilder) -> PageText {
        let ordered = page.lines.enumerated().sorted { a, b in
            let topA = a.element.top ?? 0
            let topB = b.element.top ?? 0
            if topA != topB { return topA < topB }
            let leftA = a.element.x ?? sideMargin
            let leftB = b.element.x ?? sideMargin
            if leftA != leftB { return leftA < leftB }
            return a.offset < b.offset
        }.map { $0.element }
        let placed: [(line: Line, bounds: CGRect)] = ordered.map { line in
            let size = line.fontSize ?? bodyFontSize
            let left = line.x ?? (sideMargin + line.indent)
            let lineWidth = line.width ?? (page.width - 2 * sideMargin - line.indent)
            return (line, CGRect(x: left, y: line.top ?? 0, width: lineWidth, height: size * lineHeightFactor))
        }
        return pageText(index: index, width: page.width, height: page.height, placed: placed)
    }

    /// Turns placed lines (already in reading order) into a page: ranges point into the joined text.
    private static func pageText(index: Int, width: Double, height: Double,
                                 placed: [(line: Line, bounds: CGRect)]) -> PageText {
        var records: [LineRecord] = []
        var location = 0
        for (lineIndex, item) in placed.enumerated() {
            let length = item.line.text.utf16.count
            records.append(LineRecord(
                pageIndex: index, lineIndex: lineIndex,
                rangeLocation: location, rangeLength: length,
                rawText: item.line.text, text: item.line.text,
                fontSize: item.line.fontSize ?? bodyFontSize, isBold: item.line.isBold, fontName: nil,
                bounds: item.bounds,
                removedFootnoteMarkers: []))
            location += length + 1 // the newline that joins the lines
        }
        return PageText(pageIndex: index, width: width, height: height,
                        text: placed.map { $0.line.text }.joined(separator: "\n"), lines: records)
    }
}
