import Testing
import Foundation
@testable import AudiobookCore

@Suite struct PDFIngestorTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ingest-\(UUID())")

    @Test func ingestsFixtureEndToEnd() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let ingestor = PDFIngestor(importer: BookImporter(booksDirectory: dir))
        let book = try ingestor.ingest(Fixture.noOutline.url)

        #expect(FileManager.default.fileExists(atPath: book.file.storedPDFURL.path))
        #expect(book.document.pages.count == 6)
        #expect(book.document.bodyFontSize == 12)
        #expect(!book.metadata.title.isEmpty)
        #expect(book.coverPNG != nil)
    }

    @Test func secondImportOfSameFileIsDuplicate() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let ingestor = PDFIngestor(importer: BookImporter(booksDirectory: dir))
        let first = try ingestor.ingest(Fixture.withOutline.url)
        #expect(throws: IngestError.duplicate(existingBookID: first.file.bookID)) {
            _ = try ingestor.ingest(Fixture.withOutline.url, knownHashes: [first.file.sha256: first.file.bookID])
        }
    }

    @Test func unreadableFileIsNotCopied() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bad = dir.appendingPathComponent("not-a.pdf")
        try Data("hello".utf8).write(to: bad)
        let id = UUID()
        #expect(throws: IngestError.unreadable) {
            _ = try PDFIngestor(importer: BookImporter(booksDirectory: dir)).ingest(bad, bookID: id)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(id.uuidString).path))
    }
}
