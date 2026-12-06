import Foundation
import PDFKit

/// Opens a PDF and checks that it can be turned into an audiobook:
/// readable, not password protected, and containing real text (not a scan).
public struct PDFOpener: Sendable {
    /// Median non-whitespace characters per page below this count means "scanned".
    static let minimumMedianCharacters = 50

    public init() {}

    public func open(_ url: URL) throws(IngestError) -> PDFDocument {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw .unreadable
        }
        if document.isLocked {
            // Many books only have an owner (permissions) password; the empty
            // user password opens them.
            if !document.unlock(withPassword: "") || document.isLocked {
                throw .needsPassword
            }
        }
        guard document.pageCount > 0 else { throw .unreadable }

        var counts: [Int] = []
        counts.reserveCapacity(document.pageCount)
        for index in 0..<document.pageCount {
            let text = document.page(at: index)?.string ?? ""
            counts.append(text.unicodeScalars.reduce(0) { $0 + (CharacterSet.whitespacesAndNewlines.contains($1) ? 0 : 1) })
        }
        counts.sort()
        let n = counts.count
        let median = n % 2 == 1 ? Double(counts[n / 2]) : Double(counts[n / 2 - 1] + counts[n / 2]) / 2
        if median < Double(Self.minimumMedianCharacters) { throw .scanned }
        return document
    }
}
