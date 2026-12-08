import Foundation

/// Saves each book's `BookPlaybackState` as `Books/<id>/position.json` (atomic writes).
public actor PositionStore {
    private let booksDirectory: URL

    public init(booksDirectory: URL) {
        self.booksDirectory = booksDirectory
    }

    private func fileURL(_ bookID: UUID) -> URL {
        booksDirectory.bookFolder(bookID).appendingPathComponent("position.json")
    }

    /// The saved state, or nil when there is none or the file cannot be read (never throws for a bad file).
    public func load(bookID: UUID) -> BookPlaybackState? {
        JSONFile.readIfPresent(BookPlaybackState.self, from: fileURL(bookID))
    }

    /// Writes the state atomically, creating the book's folder when missing.
    public func save(_ state: BookPlaybackState) throws {
        try JSONFile.write(state, to: fileURL(state.bookID))
    }

    /// Deletes the saved state; does nothing when there is none.
    public func remove(bookID: UUID) {
        try? FileManager.default.removeItem(at: fileURL(bookID))
    }
}
