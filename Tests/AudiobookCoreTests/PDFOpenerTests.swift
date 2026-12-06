import Testing
import Foundation
import PDFKit
import CoreGraphics
import CoreText
@testable import AudiobookCore

@Suite struct PDFOpenerTests {
    let opener = PDFOpener()

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("opener-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Draws a PDF; `text` nil gives blank pages, "image" gives a filled-rectangle-only page.
    private func makePDF(at url: URL, pages: Int, text: String?, drawBox: Bool = false) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        for _ in 0..<pages {
            ctx.beginPDFPage(nil)
            if drawBox {
                ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
                ctx.fill(CGRect(x: 50, y: 50, width: 400, height: 600))
            }
            if let text {
                let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
                let attr = NSAttributedString(string: text, attributes: [.font: font])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textPosition = CGPoint(x: 72, y: 700)
                CTLineDraw(line, ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    private let sample = "The quick brown fox jumps over the lazy dog again and again and again until the page is full."

    @Test func fixturesOpen() throws {
        for fixture in [Fixture.withOutline, .noOutline, .metadata] {
            let doc = try opener.open(fixture.url)
            #expect(doc.pageCount > 0)
        }
    }

    @Test func textFileRenamedPDFIsUnreadable() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("fake.pdf")
        try "just some text, not a pdf".write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: IngestError.unreadable) { try opener.open(url) }
    }

    @Test func missingFileIsUnreadable() {
        let url = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).pdf")
        #expect(throws: IngestError.unreadable) { try opener.open(url) }
    }

    @Test func userPasswordNeedsPassword() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain.pdf")
        makePDF(at: plain, pages: 2, text: sample)
        let locked = dir.appendingPathComponent("locked.pdf")
        let ok = PDFDocument(url: plain)!.write(to: locked, withOptions: [
            .userPasswordOption: "user-pw", .ownerPasswordOption: "owner-pw"])
        #expect(ok)
        #expect(throws: IngestError.needsPassword) { try opener.open(locked) }
    }

    @Test func ownerOnlyPasswordOpensAndTextReadable() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain.pdf")
        makePDF(at: plain, pages: 2, text: sample)
        let restricted = dir.appendingPathComponent("restricted.pdf")
        let ok = PDFDocument(url: plain)!.write(to: restricted, withOptions: [
            .ownerPasswordOption: "owner-pw"])
        #expect(ok)
        let doc = try opener.open(restricted)
        #expect(doc.page(at: 0)?.string?.contains("quick brown fox") == true)
    }

    @Test func blankPagesAreScanned() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("blank.pdf")
        makePDF(at: url, pages: 3, text: nil)
        #expect(throws: IngestError.scanned) { try opener.open(url) }
    }

    @Test func imageOnlyPagesAreScanned() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("image.pdf")
        makePDF(at: url, pages: 3, text: nil, drawBox: true)
        #expect(throws: IngestError.scanned) { try opener.open(url) }
    }
}
