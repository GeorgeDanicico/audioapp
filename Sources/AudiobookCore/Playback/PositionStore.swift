import Foundation

/// Saves each book's `BookPlaybackState` as `Books/<id>/position.json` (atomic writes).
public actor PositionStore {
    private let booksDirectory: URL

    public init(booksDirectory: URL) {
        self.booksDirectory = booksDirectory
    }

    private func fileURL(_ bookID: UUID) -> URL {
        booksDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("position.json")
    }

    /// The saved state, or nil when there is none or the file cannot be read (never throws for a bad file).
    public func load(bookID: UUID) -> BookPlaybackState? {
        guard let data = try? Data(contentsOf: fileURL(bookID)) else { return nil }
        return try? JSONDecoder().decode(BookPlaybackState.self, from: data)
    }

    /// Writes the state atomically, creating the book's folder when missing.
    public func save(_ state: BookPlaybackState) throws {
        let url = fileURL(state.bookID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    /// Deletes the saved state; does nothing when there is none.
    public func remove(bookID: UUID) {
        try? FileManager.default.removeItem(at: fileURL(bookID))
    }
}
