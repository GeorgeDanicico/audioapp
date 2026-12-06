import Foundation
import PDFKit
import AudiobookCore

/// App-side record of one imported book. Kept separate from core's `Book` while
/// the testing UI only needs what ingest produces.
struct AppBook: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var sha256: String
    var originalFileName: String
    var metadata: BookMetadata
    var isbns: [String]
    var pageCount: Int
    var bodyFontSize: Double
    /// Wall-clock time of the whole ingest (open, copy, extract, metadata, cover).
    var extractionSeconds: Double
    var importedAt: Date

    var displayAuthor: String { metadata.author ?? "Unknown author" }
}

/// JSON persistence for the testing UI, inside the app's Application Support:
/// `AudioApp/dev-library.json` for the list, and per book (next to the stored PDF)
/// `Books/<id>/dev-document.json` and `Books/<id>/dev-cover.png`.
/// The `dev-` prefix keeps these apart from the files core owns.
struct AppLibraryStore: Sendable {
    let booksDirectory: URL
    let libraryURL: URL

    init(booksDirectory: URL = BookImporter.defaultBooksDirectory()) {
        self.booksDirectory = booksDirectory
        libraryURL = booksDirectory.deletingLastPathComponent().appendingPathComponent("dev-library.json")
    }

    func folder(for id: UUID) -> URL {
        booksDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func pdfURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("source.pdf") }
    func coverURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("dev-cover.png") }
    private func documentURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("dev-document.json") }

    func loadBooks() throws -> [AppBook] {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([AppBook].self, from: Data(contentsOf: libraryURL))
    }

    func saveBooks(_ books: [AppBook]) throws {
        try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(books).write(to: libraryURL, options: .atomic)
    }

    /// Moves an unreadable library file aside so the next save does not overwrite it.
    func setAsideLibraryFile() throws -> URL {
        let backup = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("dev-library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: libraryURL, to: backup)
        return backup
    }

    /// Marks that the stored document was extracted by a version that keeps bookmarks, so it need not be
    /// re-extracted just to look for them.
    private func outlineMarkerURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("dev-outline-checked") }

    func saveFiles(for id: UUID, document: ExtractedDocument, coverPNG: Data?) throws {
        try JSONEncoder().encode(document).write(to: documentURL(for: id), options: .atomic)
        try? Data().write(to: outlineMarkerURL(for: id))
        try coverPNG?.write(to: coverURL(for: id), options: .atomic)
    }

    func loadDocument(for id: UUID) throws -> ExtractedDocument {
        try JSONDecoder().decode(ExtractedDocument.self, from: Data(contentsOf: documentURL(for: id)))
    }

    /// Loads the document for chapter detection. A book imported before `ExtractedDocument.outline` existed has
    /// no bookmarks stored; its stored PDF is extracted again once (a few seconds for a big book), the new
    /// document replaces the stored one, and a marker file prevents repeating this for books without bookmarks.
    /// Any failure falls back to the stored document, which detection handles through the contents or chunks.
    func loadDocumentForDetection(for id: UUID) throws -> ExtractedDocument {
        let stored = try loadDocument(for: id)
        let marker = outlineMarkerURL(for: id)
        guard stored.outline == nil, !FileManager.default.fileExists(atPath: marker.path),
              FileManager.default.fileExists(atPath: pdfURL(for: id).path) else { return stored }
        try? Data().write(to: marker)
        guard let pdf = try? PDFOpener().open(pdfURL(for: id)) else { return stored }
        let fresh = LineExtractor().extract(pdf)
        guard fresh.pages.count == stored.pages.count else { return stored }
        try? JSONEncoder().encode(fresh).write(to: documentURL(for: id), options: .atomic)
        return fresh
    }

    func removeFiles(for id: UUID) throws {
        let url = folder(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
