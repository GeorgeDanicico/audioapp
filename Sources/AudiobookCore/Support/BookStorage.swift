import Foundation

extension URL {
    /// `<self>/<bookID>/`: the folder that holds everything stored for one book, where `self` is the books directory.
    func bookFolder(_ bookID: UUID) -> URL {
        appendingPathComponent(bookID.uuidString, isDirectory: true)
    }
}

/// Atomic JSON reads and writes of the app's stored files.
enum JSONFile {
    /// Encodes `value` and writes it atomically (temporary file, then rename), creating the parent folder when missing.
    static func write(_ value: some Encodable, to url: URL, encoder: JSONEncoder = JSONEncoder()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    /// The decoded file; throws when it is missing or unreadable.
    static func read<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try decoder.decode(type, from: Data(contentsOf: url))
    }

    /// The decoded file, or nil when it is missing or unreadable.
    static func readIfPresent<T: Decodable>(_ type: T.Type, from url: URL,
                                            decoder: JSONDecoder = JSONDecoder()) -> T? {
        try? read(type, from: url, decoder: decoder)
    }
}
