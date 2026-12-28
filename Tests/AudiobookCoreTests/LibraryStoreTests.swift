import Foundation
import PDFKit
import Testing
@testable import AudiobookCore

@Suite("LibraryStore")
struct LibraryStoreTests {
    /// A temporary `Books` folder; the library list lives next to it.
    private func makeStore() -> (LibraryStore, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        return (LibraryStore(booksDirectory: root.appendingPathComponent("Books", isDirectory: true)), root)
    }

    private func makeBook(id: UUID = UUID(), title: String = "T") -> LibraryBook {
        LibraryBook(id: id, sha256: "abc", originalFileName: "t.pdf",
                    metadata: BookMetadata(title: title, titleSource: .pdfInfo, author: "A", authorSource: .pdfInfo),
                    isbns: ["9780000000002"], pageCount: 12, bodyFontSize: 11, extractionSeconds: 0.5,
                    importedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func document(pages: Int) -> ExtractedDocument {
        ExtractedDocument(pages: (0..<pages).map { PageText(pageIndex: $0, width: 600, height: 800, text: "", lines: []) },
                          bodyFontSize: 11)
    }

    @Test("Missing library file loads as empty")
    func missingLibrary() throws {
        let (store, _) = makeStore()
        #expect(try store.loadBooks().isEmpty)
    }

    @Test("Books round trip through dev-library.json next to the books folder")
    func roundTrip() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let books = [makeBook(title: "One"), makeBook(title: "Two")]
        try store.saveBooks(books)
        #expect(store.libraryURL == root.appendingPathComponent("dev-library.json"))
        #expect(try store.loadBooks() == books)
    }

    @Test("A library file from earlier builds still decodes")
    func decodesExistingFormat() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
        [{"bodyFontSize":11,"extractionSeconds":0.5,"id":"11111111-2222-3333-4444-555555555555",
          "importedAt":"2023-11-14T22:13:20Z","isbns":[],"metadata":{"title":"Old","titleSource":"pdfInfo",
          "authorSource":"none"},"originalFileName":"old.pdf","pageCount":3,"sha256":"ff"}]
        """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: store.libraryURL)
        let books = try store.loadBooks()
        #expect(books.count == 1)
        #expect(books[0].metadata.title == "Old")
        #expect(books[0].displayAuthor == "Unknown author")
        #expect(books[0].importedAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test("An unreadable library throws and can be set aside")
    func setAside() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: store.libraryURL)
        #expect(throws: (any Error).self) { try store.loadBooks() }
        let backup = try store.setAsideLibraryFile()
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(backup.lastPathComponent.hasPrefix("dev-library-unreadable-"))
        #expect(try store.loadBooks().isEmpty)
    }

    @Test("The document is read from ingest's document.json")
    func documentFromIngest() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let doc = document(pages: 2)
        try BookImporter(booksDirectory: store.booksDirectory).saveDocument(doc, bookID: id)
        try store.saveFiles(for: id, coverPNG: Data([1, 2, 3]))
        #expect(try store.loadDocument(for: id) == doc)
        #expect(try Data(contentsOf: store.coverURL(for: id)) == Data([1, 2, 3]))
        // Only one copy of the document is written per import.
        let names = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: id).path)
        #expect(!names.contains("dev-document.json"))
    }

    @Test("A dev-document.json from earlier builds wins over document.json")
    func refreshedDocumentWins() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        try BookImporter(booksDirectory: store.booksDirectory).saveDocument(document(pages: 1), bookID: id)
        let refreshed = document(pages: 3)
        try JSONEncoder().encode(refreshed)
            .write(to: store.folder(for: id).appendingPathComponent("dev-document.json"))
        #expect(try store.loadDocument(for: id) == refreshed)
    }

    @Test("Loading a missing document throws")
    func missingDocument() {
        let (store, _) = makeStore()
        #expect(throws: (any Error).self) { try store.loadDocument(for: UUID()) }
    }

    /// Stores a book whose document has no `extractorVersion`, as older builds saved it, with an outdated line.
    private func saveOldBook(_ store: LibraryStore, id: UUID, pageCount: Int? = nil, pdf: Data?) throws {
        var old = LineExtractor().extract(try #require(PDFDocument(url: Fixture.withOutline.url)))
        old.extractorVersion = nil
        old.outline = nil
        old.pages[0].lines[0].text = "outdated"
        if let pageCount { old.pages.removeLast(old.pages.count - pageCount) }
        let importer = BookImporter(booksDirectory: store.booksDirectory)
        try importer.saveDocument(old, bookID: id)
        let json = try String(contentsOf: importer.documentURL(bookID: id), encoding: .utf8)
        #expect(!json.contains("extractorVersion"))
        try pdf?.write(to: store.pdfURL(for: id))
    }

    @Test("A document from an older extractor is extracted again once")
    func refreshesOldDocument() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        try saveOldBook(store, id: id, pdf: Data(contentsOf: Fixture.withOutline.url))

        let first = try store.loadDocument(for: id)
        #expect(first == LineExtractor().extract(try #require(PDFDocument(url: Fixture.withOutline.url))))
        #expect(first.extractorVersion == LineExtractor.version)
        #expect(first.outline != nil)

        // Change the saved copy: a second extraction would undo it.
        var saved = first
        saved.pages[0].lines[0].text = "from disk"
        try JSONEncoder().encode(saved).write(to: store.folder(for: id).appendingPathComponent("dev-document.json"))
        #expect(try store.loadDocument(for: id) == saved)
        #expect(try store.loadDocumentForDetection(for: id) == saved)
    }

    @Test("A document that cannot be extracted again is used as stored", arguments: ["missing", "unreadable", "other pages"])
    func refreshFallsBack(problem: String) throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let pdf: Data? = switch problem {
        case "missing": nil
        case "unreadable": Data("not a PDF".utf8)
        default: try Data(contentsOf: Fixture.withOutline.url)
        }
        try saveOldBook(store, id: id, pageCount: problem == "other pages" ? 9 : nil, pdf: pdf)
        let loaded = try store.loadDocument(for: id)
        #expect(loaded.pages[0].lines[0].text == "outdated")
        #expect(loaded.extractorVersion == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: id).path)
        #expect(!names.contains("dev-document.json"))
    }

    @Test("Removing files deletes the book's folder and tolerates a missing one")
    func removeFiles() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        try BookImporter(booksDirectory: store.booksDirectory).saveDocument(document(pages: 1), bookID: id)
        try store.removeFiles(for: id)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: id).path))
        try store.removeFiles(for: id)
    }
}
