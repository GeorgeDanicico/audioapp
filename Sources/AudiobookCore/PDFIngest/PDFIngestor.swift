import Foundation
import PDFKit

/// Everything Milestone 1.1 produces for one imported book.
public struct IngestedBook: Sendable {
    /// Where the copy of the PDF lives in the app's container, and its SHA-256.
    public let file: ImportedFile
    /// Title and author from the PDF itself (title page / Info fields / file name).
    /// Run `BookLookup.improve(_:isbns:)` afterwards to fill gaps online, if the user allows it.
    public let metadata: BookMetadata
    /// ISBN-13s printed in the book, labelled ones first.
    public let isbns: [String]
    /// PNG cover, rendered from the first non-blank page.
    public let coverPNG: Data?
    /// Lines with font and position for every page; input to chapter detection and cleanup.
    public let document: ExtractedDocument
}

/// Runs the ingest steps in order: open and check, copy into the container,
/// extract lines, then title/author, ISBNs and cover. The online lookup is not
/// part of it, so an import never waits on the network.
public struct PDFIngestor: Sendable {
    public let importer: BookImporter

    public init(importer: BookImporter = BookImporter(booksDirectory: BookImporter.defaultBooksDirectory())) {
        self.importer = importer
    }

    /// - Parameter knownHashes: SHA-256 of every book already in the library, mapped to its id.
    /// - Throws: `IngestError` (unreadable, needsPassword, scanned, duplicate) or a file-system error.
    public func ingest(_ source: URL, bookID: UUID = UUID(),
                       knownHashes: [String: UUID] = [:]) throws -> IngestedBook {
        try Signposts.signposter.withIntervalSignpost("Import") { () throws -> IngestedBook in
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            // Check before copying: a password-protected or scanned PDF never enters the container.
            let pdf = try PDFOpener().open(source)
            let file = try importer.importPDF(at: source, bookID: bookID, knownHashes: knownHashes)

            let extracted = LineExtractor().extract(pdf)
            // Keep the lines on disk (Books/<id>/document.json) so cleanup never re-extracts.
            do { try importer.saveDocument(extracted, bookID: file.bookID) } catch {
                try? FileManager.default.removeItem(at: file.storedPDFURL.deletingLastPathComponent())
                throw error
            }
            // Measured once per book; a failure here is not fatal (cleanup profiles again on first use).
            try? importer.saveLayout(LayoutProfiler().profile(extracted), bookID: file.bookID)
            var metadata = MetadataExtractor().extract(from: pdf, extracted: extracted, fileURL: source)
            let isbns = ISBNFinder().findISBNs(in: extracted.pages)
            metadata.isbn = isbns.first
            let cover = CoverRenderer().coverPNG(for: pdf)

            return IngestedBook(file: file, metadata: metadata, isbns: isbns, coverPNG: cover, document: extracted)
        }
    }
}
