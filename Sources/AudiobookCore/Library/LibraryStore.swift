import Foundation

/// One imported book as the library lists it.
public struct LibraryBook: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var sha256: String
    public var originalFileName: String
    public var metadata: BookMetadata
    public var isbns: [String]
    public var pageCount: Int
    public var bodyFontSize: Double
    /// Wall-clock time of the whole ingest (open, copy, extract, metadata, cover).
    public var extractionSeconds: Double
    public var importedAt: Date

    public var displayAuthor: String { metadata.author ?? "Unknown author" }

    public init(id: UUID, sha256: String, originalFileName: String, metadata: BookMetadata, isbns: [String],
                pageCount: Int, bodyFontSize: Double, extractionSeconds: Double, importedAt: Date = Date()) {
        self.id = id; self.sha256 = sha256; self.originalFileName = originalFileName
        self.metadata = metadata; self.isbns = isbns; self.pageCount = pageCount
        self.bodyFontSize = bodyFontSize; self.extractionSeconds = extractionSeconds; self.importedAt = importedAt
    }
}

/// JSON persistence of the library inside Application Support: `AudioApp/dev-library.json` for the list, and per
/// book (next to the stored PDF and the ingested `document.json`) `Books/<id>/dev-cover.png`.
/// The `dev-` names come from the first builds and are kept so existing libraries keep loading.
public struct LibraryStore: Sendable {
    public let booksDirectory: URL
    public let libraryURL: URL

    public init(booksDirectory: URL = BookImporter.defaultBooksDirectory()) {
        self.booksDirectory = booksDirectory
        libraryURL = booksDirectory.deletingLastPathComponent().appendingPathComponent("dev-library.json")
    }

    public func folder(for id: UUID) -> URL { booksDirectory.bookFolder(id) }
    public func pdfURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("source.pdf") }
    public func coverURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("dev-cover.png") }

    /// The document written by ingest (`BookImporter.saveDocument`).
    private func documentURL(for id: UUID) -> URL { BookImporter(booksDirectory: booksDirectory).documentURL(bookID: id) }
    /// A copy of the document that older builds wrote at import, and that `loadDocument` writes when it extracts again; it wins
    /// over `document.json` when present.
    private func refreshedDocumentURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("dev-document.json") }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Library list

    public func loadBooks() throws -> [LibraryBook] {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return [] }
        return try JSONFile.read([LibraryBook].self, from: libraryURL, decoder: Self.decoder)
    }

    public func saveBooks(_ books: [LibraryBook]) throws {
        try JSONFile.write(books, to: libraryURL, encoder: Self.encoder)
    }

    /// Moves an unreadable library file aside so the next save does not overwrite it.
    public func setAsideLibraryFile() throws -> URL {
        let backup = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("dev-library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: libraryURL, to: backup)
        return backup
    }

    // MARK: - Per-book files

    /// Saves what the library keeps next to an ingested book (its document is already saved by ingest).
    public func saveFiles(for id: UUID, coverPNG: Data?) throws {
        try coverPNG?.write(to: coverURL(for: id), options: .atomic)
    }

    /// Loads the book's document. One made by another version of `LineExtractor` is extracted again from the
    /// stored PDF (a few seconds for a big book) and saved, so this happens once per version.
    /// Any failure falls back to the stored document.
    public func loadDocument(for id: UUID) throws -> ExtractedDocument {
        let refreshed = refreshedDocumentURL(for: id)
        let url = FileManager.default.fileExists(atPath: refreshed.path) ? refreshed : documentURL(for: id)
        let stored = try JSONFile.read(ExtractedDocument.self, from: url)
        guard stored.extractorVersion != LineExtractor.version,
              let pdf = try? PDFOpener().open(pdfURL(for: id)) else { return stored }
        let fresh = LineExtractor().extract(pdf)
        guard fresh.pages.count == stored.pages.count else { return stored }
        try? JSONFile.write(fresh, to: refreshed)
        return fresh
    }

    /// What to delete from the output folder to remove the book's finished audio: its whole audio folder, which
    /// also covers files left by earlier renders. When another book with the same title uses that folder too,
    /// only this book's own chapter files. Reads the render state, so call it before `removeFiles(for:)`.
    public func audioItems(for id: UUID) -> [URL] {
        let store = RenderStore(booksDirectory: booksDirectory)
        let otherFolders = Set(store.allPlans().filter { $0.plan.bookID != id }
            .map { RenderFileNames.sanitize($0.plan.bookTitle).lowercased() })
        let filesByFolder = Dictionary(grouping: store.readyFiles(id)) { $0.deletingLastPathComponent() }
        return filesByFolder.flatMap { folder, files in
            otherFolders.contains(folder.lastPathComponent.lowercased()) ? files : [folder]
        }
    }

    /// Loads the document for chapter detection. `loadDocument` already brings old documents up to date,
    /// bookmarks included.
    public func loadDocumentForDetection(for id: UUID) throws -> ExtractedDocument {
        try loadDocument(for: id)
    }

    public func removeFiles(for id: UUID) throws {
        let url = folder(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
