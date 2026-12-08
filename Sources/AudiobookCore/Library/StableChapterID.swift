import CryptoKit
import Foundation

extension DetectedChapter {
    /// Name-based UUID (SHA-256, version 5 layout) from the book id, the chapter's range and its heading lines,
    /// so the same chapter gets the same id on every launch even though detection runs again.
    /// Render state, finished files and playback positions are keyed by it: never change the derivation.
    public func stableID(bookID: UUID) -> UUID {
        let name = "\(bookID.uuidString)|\(start.pageIndex):\(start.lineIndex)"
            + "|\(end.pageIndex):\(end.lineIndex)|\(headingLines)"
        var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension DetectionResult {
    /// Stable ids of every detected chapter, in order.
    public func chapterIDs(bookID: UUID) -> [UUID] {
        chapters.map { $0.stableID(bookID: bookID) }
    }
}
