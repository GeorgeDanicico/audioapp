import Foundation

/// Persistence abstraction for the library of books.
public protocol LibraryStore: Sendable {
    func loadBooks() async throws -> [Book]
    func saveBooks(_ books: [Book]) async throws
}

/// Stores the library as a single JSON file (default: Application Support/AudioApp/library.json).
public actor JSONLibraryStore: LibraryStore {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.fileURL = base.appendingPathComponent("AudioApp", isDirectory: true)
                .appendingPathComponent("library.json")
        }
    }

    public func loadBooks() throws -> [Book] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Book].self, from: data)
    }

    public func saveBooks(_ books: [Book]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(books).write(to: fileURL, options: .atomic)
    }
}
