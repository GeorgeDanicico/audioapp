import AppKit
import Foundation
import PDFKit
import Testing
@testable import AudiobookCore

private func decodedPixelSize(_ data: Data) -> (width: Int, height: Int)? {
    guard let rep = NSBitmapImageRep(data: data) else { return nil }
    return (rep.pixelsWide, rep.pixelsHigh)
}

@Test func coverRendererProducesPNGOfRequestedHeight() throws {
    let renderer = CoverRenderer()
    for fixture in [Fixture.withOutline, .noOutline] {
        let document = try #require(PDFDocument(url: fixture.url))
        let png = try #require(renderer.coverPNG(for: document))
        let size = try #require(decodedPixelSize(png))
        #expect(size.height == 600)
        #expect(size.width > 0)
    }
}

@Test func coverRendererSkipsBlankFirstPage() throws {
    let renderer = CoverRenderer()
    let url = Fixture.noOutline.url

    // Reference: the fixture's page 0 on its own. After a blank page is inserted in front,
    // that page becomes index 1, which is the "second page" the cover should come from.
    let reference = try #require(PDFDocument(url: url))
    for index in stride(from: reference.pageCount - 1, to: 0, by: -1) {
        reference.removePage(at: index)
    }
    #expect(reference.pageCount == 1)
    let expected = try #require(renderer.coverPNG(for: reference))

    let document = try #require(PDFDocument(url: url))
    let blank = PDFPage()
    #expect(renderer.isLikelyBlank(blank))
    document.insert(blank, at: 0)
    #expect(!renderer.isLikelyBlank(try #require(document.page(at: 1))))

    let actual = try #require(renderer.coverPNG(for: document))
    #expect(actual == expected)
}

@Test func coverRendererEmptyDocumentIsNil() {
    #expect(CoverRenderer().coverPNG(for: PDFDocument()) == nil)
}
