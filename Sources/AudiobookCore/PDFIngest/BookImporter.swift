import Foundation
import CryptoKit

/// A PDF copied into the app's storage.
public struct ImportedFile: Sendable, Hashable {
    public let bookID: UUID
    public let storedPDFURL: URL
    public let sha256: String

    public init(bookID: UUID, storedPDFURL: URL, sha256: String) {
        self.bookID = bookID; self.storedPDFURL = storedPDFURL; self.sha256 = sha256
    }
}

/// Copies PDFs into `<booksDirectory>/<book-id>/source.pdf`, so a book keeps
/// working if the user moves or deletes the original.
public struct BookImporter: Sendable {
    public let booksDirectory: URL

    public init(booksDirectory: URL) {
        self.booksDirectory = booksDirectory
    }

    /// Application Support/AudioApp/Books
    public static func defaultBooksDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AudioApp", isDirectory: true)
            .appendingPathComponent("Books", isDirectory: true)
    }

    /// Lowercase hex SHA-256 of the file's bytes, read in 1 MiB chunks.
    public func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func importPDF(at source: URL, bookID: UUID = UUID(),
                          knownHashes: [String: UUID]) throws -> ImportedFile {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let hash = try sha256(of: source)
        if let existing = knownHashes[hash] {
            throw IngestError.duplicate(existingBookID: existing)
        }

        let fm = FileManager.default
        let folder = booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        let finalURL = folder.appendingPathComponent("source.pdf")
        let tempURL = folder.appendingPathComponent("source.pdf.partial")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: tempURL)
            try fm.moveItem(at: tempURL, to: finalURL)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        return ImportedFile(bookID: bookID, storedPDFURL: finalURL, sha256: hash)
    }

    // MARK: - Extracted document

    public func documentURL(bookID: UUID) -> URL {
        booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("document.json")
    }

    /// Writes `Books/<id>/document.json` (compact JSON, atomic) so cleanup never has to re-extract.
    public func saveDocument(_ document: ExtractedDocument, bookID: UUID) throws {
        let url = documentURL(bookID: bookID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(document).write(to: url, options: .atomic)
    }

    public func loadDocument(bookID: UUID) throws -> ExtractedDocument {
        try JSONDecoder().decode(ExtractedDocument.self, from: Data(contentsOf: documentURL(bookID: bookID)))
    }

    // MARK: - Layout and cleaned chapters

    public func layoutURL(bookID: UUID) -> URL {
        booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("layout.json")
    }

    /// Writes `Books/<id>/layout.json` (atomic), next to document.json.
    public func saveLayout(_ layout: BookLayout, bookID: UUID) throws {
        let url = layoutURL(bookID: bookID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(layout).write(to: url, options: .atomic)
    }

    /// The saved layout, or nil when the book has none (imported before 1.3) or the file is unreadable.
    public func loadLayout(bookID: UUID) -> BookLayout? {
        guard let data = try? Data(contentsOf: layoutURL(bookID: bookID)) else { return nil }
        return try? JSONDecoder().decode(BookLayout.self, from: data)
    }

    /// The saved layout; books without one are profiled now and the result is saved for next time.
    public func layout(for document: ExtractedDocument, bookID: UUID) -> BookLayout {
        if let saved = loadLayout(bookID: bookID) { return saved }
        let layout = LayoutProfiler().profile(document)
        try? saveLayout(layout, bookID: bookID)
        return layout
    }

    public func cleanedChapterURL(bookID: UUID, chapterID: UUID) -> URL {
        booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("chapters", isDirectory: true)
            .appendingPathComponent("\(chapterID.uuidString).clean.json")
    }

    private struct CleanedCacheFile: Codable {
        var range: ChapterRange
        var chapter: CleanedChapter
        /// What else the result depends on (cleanup version, options, title); nil in files from before it existed.
        var key: String?
    }

    /// Cache key for everything besides the range that changes a cleaned chapter. Bump
    /// `TextCleaner.version` whenever cleanup output changes, so old cached chapters are cleaned again.
    public static func cleanedCacheKey(isBodyChapter: Bool = true, language: String? = nil,
                                       fallbackTitle: String? = nil) -> String {
        "v\(TextCleaner.version)|body=\(isBodyChapter)|lang=\(language ?? "")|title=\(fallbackTitle ?? "")"
    }

    /// Writes `Books/<id>/chapters/<chapterID>.clean.json` together with the range and key it was cleaned for.
    public func saveCleanedChapter(_ chapter: CleanedChapter, range: ChapterRange, bookID: UUID,
                                   key: String = BookImporter.cleanedCacheKey()) throws {
        let url = cleanedChapterURL(bookID: bookID, chapterID: range.chapterID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(CleanedCacheFile(range: range, chapter: chapter, key: key)).write(to: url, options: .atomic)
    }

    /// The cached chapter, or nil when there is none, it is unreadable, or it was cleaned for a different
    /// range, cleanup version, options or title.
    public func loadCleanedChapter(bookID: UUID, range: ChapterRange,
                                   key: String = BookImporter.cleanedCacheKey()) -> CleanedChapter? {
        guard let data = try? Data(contentsOf: cleanedChapterURL(bookID: bookID, chapterID: range.chapterID)),
              let file = try? JSONDecoder().decode(CleanedCacheFile.self, from: data),
              file.range == range, file.key == key else { return nil }
        return file.chapter
    }

    /// Cached result when still valid, else cleans (with the saved layout) and caches.
    public func cleanedChapter(document: ExtractedDocument, range: ChapterRange, bookID: UUID,
                               isBodyChapter: Bool = true, language: String? = nil,
                               fallbackTitle: String? = nil) -> CleanedChapter {
        let key = Self.cleanedCacheKey(isBodyChapter: isBodyChapter, language: language, fallbackTitle: fallbackTitle)
        if let cached = loadCleanedChapter(bookID: bookID, range: range, key: key) { return cached }
        let out = TextCleaner.clean(document: document, range: range, layout: layout(for: document, bookID: bookID),
                                    isBodyChapter: isBodyChapter, language: language, fallbackTitle: fallbackTitle)
        try? saveCleanedChapter(out, range: range, bookID: bookID, key: key)
        return out
    }
}
