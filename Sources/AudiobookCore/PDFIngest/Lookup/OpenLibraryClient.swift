import Foundation

/// Minimal HTTP abstraction so tests can run without a network.
public protocol HTTPFetching: Sendable {
    func data(from url: URL) async throws -> (Data, URLResponse)
}

/// Default fetcher: URLSession with a 10 s timeout and a generic User-Agent.
public struct URLSessionFetcher: HTTPFetching {
    public static let userAgent = "AudioApp/0.1 (open-source audiobook app)"
    public init() {}
    public func data(from url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        config.httpCookieStorage = nil
        return try await URLSession(configuration: config).data(for: request)
    }
}

public struct LookupResult: Sendable, Hashable {
    public var title: String
    public var authors: [String]
    public var coverURL: URL?
    public var isbn: String?
    public init(title: String, authors: [String], coverURL: URL? = nil, isbn: String? = nil) {
        self.title = title; self.authors = authors; self.coverURL = coverURL; self.isbn = isbn
    }
}

/// Looks books up on Open Library. Every failure means "no result"; it never throws.
public struct OpenLibraryClient: Sendable {
    private let fetcher: HTTPFetching
    public init(fetcher: HTTPFetching = URLSessionFetcher()) { self.fetcher = fetcher }

    private struct Response: Decodable { var docs: [Doc]? }
    private struct Doc: Decodable {
        var title: String?
        var author_name: [String]?
        var cover_i: Int?
        var isbn: [String]?
    }

    private static let fields = "title,author_name,cover_i,isbn"

    public func lookup(isbn: String) async -> LookupResult? {
        let digits = isbn.filter { $0.isNumber || $0 == "X" || $0 == "x" }
        guard !digits.isEmpty else { return nil }
        guard let docs = await fetch([("isbn", digits), ("fields", Self.fields), ("limit", "1")]),
              let doc = docs.first, let title = doc.title, !title.isEmpty else { return nil }
        // The doc's isbn list covers all editions; report the one that was asked for.
        return Self.result(doc, title: title, isbn: digits)
    }

    public func search(title: String, author: String?) async -> LookupResult? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var items = [("title", t)]
        if let a = author?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { items.append(("author", a)) }
        items += [("fields", Self.fields), ("limit", "5")]
        guard let docs = await fetch(items) else { return nil }
        for doc in docs {
            guard let dt = doc.title, Self.titlesMatch(t, dt) else { continue }
            let isbn13 = doc.isbn?.first { $0.count == 13 && ISBNFinder.isValidISBN13($0) }
            return Self.result(doc, title: dt, isbn: isbn13)
        }
        return nil
    }

    private func fetch(_ items: [(String, String)]) async -> [Doc]? {
        var c = URLComponents(string: "https://openlibrary.org/search.json")!
        c.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = c.url else { return nil }
        do {
            let (data, response) = try await fetcher.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(Response.self, from: data).docs ?? []
        } catch { return nil }
    }

    private static func result(_ doc: Doc, title: String, isbn: String?) -> LookupResult {
        let cover = doc.cover_i.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-L.jpg") }
        return LookupResult(title: title, authors: doc.author_name ?? [], coverURL: cover, isbn: isbn)
    }

    // MARK: - Title matching

    /// Lowercase, drop subtitle after ":", strip punctuation and a leading "the"/"a".
    static func normalizedWords(_ s: String) -> [String] {
        var t = s.lowercased()
        if let i = t.firstIndex(of: ":") { t = String(t[..<i]) }
        let cleaned = t.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        var words = String(cleaned).split(separator: " ").map(String.init)
        if words.count > 1, words[0] == "the" || words[0] == "a" { words.removeFirst() }
        return words
    }

    static func titlesMatch(_ a: String, _ b: String) -> Bool {
        let wa = normalizedWords(a), wb = normalizedWords(b)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        if wa == wb { return true }
        let sa = Set(wa), sb = Set(wb)
        return Double(sa.intersection(sb).count) / Double(sa.union(sb).count) >= 0.8
    }
}
