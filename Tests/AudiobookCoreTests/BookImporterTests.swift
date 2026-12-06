import Testing
import Foundation
@testable import AudiobookCore

@Suite struct BookImporterTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("importer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func sha256KnownValue() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.bin")
        try Data("abc".utf8).write(to: file)
        let hash = try BookImporter(booksDirectory: dir).sha256(of: file)
        #expect(hash == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func sha256LargerThanOneChunk() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("big.bin")
        try Data(repeating: 0x61, count: 3_000_000).write(to: file)
        let importer = BookImporter(booksDirectory: dir)
        let a = try importer.sha256(of: file)
        #expect(a.count == 64)
        #expect(a == a.lowercased())
    }

    @Test func importCopiesBytes() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("orig.pdf")
        let bytes = Data((0..<5000).map { UInt8($0 % 251) })
        try bytes.write(to: source)
        let books = dir.appendingPathComponent("Books")
        let id = UUID()
        let result = try BookImporter(booksDirectory: books).importPDF(at: source, bookID: id, knownHashes: [:])
        #expect(result.bookID == id)
        #expect(result.storedPDFURL == books.appendingPathComponent(id.uuidString).appendingPathComponent("source.pdf"))
        #expect(try Data(contentsOf: result.storedPDFURL) == bytes)
        #expect(result.sha256 == (try BookImporter(booksDirectory: books).sha256(of: source)))
        let contents = try FileManager.default.contentsOfDirectory(atPath: books.appendingPathComponent(id.uuidString).path)
        #expect(contents == ["source.pdf"])
        // Original can be deleted without affecting the copy.
        try FileManager.default.removeItem(at: source)
        #expect(FileManager.default.fileExists(atPath: result.storedPDFURL.path))
    }

    @Test func duplicateIsRejectedWithoutCopying() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("orig.pdf")
        try Data("hello".utf8).write(to: source)
        let books = dir.appendingPathComponent("Books")
        let importer = BookImporter(booksDirectory: books)
        let existing = UUID()
        let hash = try importer.sha256(of: source)
        let newID = UUID()
        #expect(throws: IngestError.duplicate(existingBookID: existing)) {
            try importer.importPDF(at: source, bookID: newID, knownHashes: [hash: existing])
        }
        #expect(!FileManager.default.fileExists(atPath: books.appendingPathComponent(newID.uuidString).path))
    }

    @Test func failureCleansUp() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let books = dir.appendingPathComponent("Books")
        let id = UUID()
        let missing = dir.appendingPathComponent("missing.pdf")
        #expect(throws: (any Error).self) {
            try BookImporter(booksDirectory: books).importPDF(at: missing, bookID: id, knownHashes: [:])
        }
        #expect(!FileManager.default.fileExists(atPath: books.appendingPathComponent(id.uuidString).path))
    }

    @Test func copyFailureRemovesBookFolder() throws {
        // Source is a directory: hashing fails or copy fails; either way no folder remains.
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let books = dir.appendingPathComponent("Books")
        let id = UUID()
        #expect(throws: (any Error).self) {
            try BookImporter(booksDirectory: books).importPDF(at: dir, bookID: id, knownHashes: [:])
        }
        #expect(!FileManager.default.fileExists(atPath: books.appendingPathComponent(id.uuidString).path))
    }

    @Test func defaultDirectoryPath() {
        let p = BookImporter.defaultBooksDirectory().path
        #expect(p.hasSuffix("Application Support/AudioApp/Books"))
    }
}
