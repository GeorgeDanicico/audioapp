import Foundation

/// Improves weak metadata using Open Library. Never overwrites good PDF/title-page values.
public struct BookLookup: Sendable {
    private let client: OpenLibraryClient
    public init(client: OpenLibraryClient) { self.client = client }

    public func improve(_ metadata: BookMetadata, isbns: [String]) async -> BookMetadata {
        var out = metadata
        let titleReplaceable = metadata.titleSource == .fileName || metadata.titleSource == .none
        let authorFillable = metadata.author == nil && metadata.authorSource == .none
        let defaultISBN = metadata.isbn ?? isbns.first

        var found: LookupResult?
        var matchedISBN: String?
        for isbn in isbns {
            if let r = await client.lookup(isbn: isbn) { found = r; matchedISBN = isbn; break }
        }
        if found == nil, titleReplaceable || authorFillable {
            let t = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { found = await client.search(title: t, author: metadata.author) }
        }

        out.isbn = matchedISBN ?? defaultISBN
        guard let r = found else { return out }
        if titleReplaceable, !r.title.isEmpty {
            out.title = r.title; out.titleSource = .onlineLookup
        }
        if authorFillable, !r.authors.isEmpty {
            out.author = r.authors.joined(separator: ", "); out.authorSource = .onlineLookup
        }
        return out
    }
}
