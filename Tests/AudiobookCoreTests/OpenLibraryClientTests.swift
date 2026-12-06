import Foundation
import Testing
@testable import AudiobookCore

/// Mock fetcher: returns canned data or throws; records requested URLs.
final class MockFetcher: HTTPFetching, @unchecked Sendable {
    enum Reply { case ok(String), status(Int, String), fail }
    private let lock = NSLock()
    private var replies: [Reply]
    private var _urls: [URL] = []
    var urls: [URL] { lock.withLock { _urls } }
    init(_ replies: Reply...) { self.replies = replies }
    func data(from url: URL) async throws -> (Data, URLResponse) {
        let reply: Reply = lock.withLock {
            _urls.append(url)
            return replies.count > 1 ? replies.removeFirst() : (replies.first ?? .fail)
        }
        switch reply {
        case .fail: throw URLError(.timedOut)
        case .ok(let s): return (Data(s.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        case .status(let c, let s): return (Data(s.utf8), HTTPURLResponse(url: url, statusCode: c, httpVersion: nil, headerFields: nil)!)
        }
    }
}

// Trimmed from real openlibrary.org responses.
enum Canned {
    static let isbnHit = #"{"numFound":1,"start":0,"numFoundExact":true,"docs":[{"author_name":["Morgan Housel"],"cover_i":10389354,"isbn":["9781804090114","0857197681","9780857197689"],"title":"The Psychology of Money"}]}"#
    static let empty = #"{"numFound":0,"start":0,"numFoundExact":true,"docs":[]}"#
    static let meditations = #"{"numFound":18949,"start":0,"docs":[{"author_name":["Marcus Aurelius"],"cover_i":211529,"isbn":["9780008425012","1519737912","9780895269225"],"title":"Meditations"}]}"#
    static let mixed = #"{"docs":[{"title":"Meditations on First Philosophy","author_name":["Descartes"]},{"title":"Meditations: A New Translation","author_name":["Marcus Aurelius"],"cover_i":5,"isbn":["9780812968255"]}]}"#
}

struct OpenLibraryClientTests {
    @Test func isbnHit() async {
        let f = MockFetcher(.ok(Canned.isbnHit))
        let r = await OpenLibraryClient(fetcher: f).lookup(isbn: "9780857197689")
        #expect(r?.title == "The Psychology of Money")
        #expect(r?.authors == ["Morgan Housel"])
        #expect(r?.isbn == "9780857197689")
        #expect(r?.coverURL?.absoluteString == "https://covers.openlibrary.org/b/id/10389354-L.jpg")
        let q = f.urls.first?.absoluteString ?? ""
        #expect(q.contains("isbn=9780857197689") && q.contains("limit=1"))
    }

    @Test func isbnNoHit() async {
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.ok(Canned.empty))).lookup(isbn: "9780857197689") == nil)
    }

    @Test func badJSON() async {
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.ok("<html>oops"))).lookup(isbn: "9780857197689") == nil)
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.ok(#"{"docs":[{"title":5}]}"#))).search(title: "X", author: nil) == nil)
    }

    @Test func http500() async {
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.status(500, Canned.isbnHit))).lookup(isbn: "9780857197689") == nil)
    }

    @Test func thrownError() async {
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.fail)).lookup(isbn: "9780857197689") == nil)
        #expect(await OpenLibraryClient(fetcher: MockFetcher(.fail)).search(title: "Meditations", author: nil) == nil)
    }

    @Test func titleSearchHitAndQuery() async {
        let f = MockFetcher(.ok(Canned.meditations))
        let r = await OpenLibraryClient(fetcher: f).search(title: "Meditations", author: "Marcus Aurelius")
        #expect(r?.authors == ["Marcus Aurelius"])
        #expect(r?.isbn == "9780008425012")
        let q = f.urls.first?.absoluteString ?? ""
        #expect(q.contains("title=Meditations") && q.contains("author=Marcus"))
    }

    @Test func titleSearchRejectsDifferentBook() async {
        let r = await OpenLibraryClient(fetcher: MockFetcher(.ok(Canned.meditations))).search(title: "Letters from a Stoic", author: nil)
        #expect(r == nil)
    }

    @Test func titleSearchSkipsToLaterMatchIgnoringSubtitle() async {
        let r = await OpenLibraryClient(fetcher: MockFetcher(.ok(Canned.mixed))).search(title: "The Meditations", author: nil)
        #expect(r?.authors == ["Marcus Aurelius"])
    }

    @Test func titleMatching() {
        #expect(OpenLibraryClient.titlesMatch("The Psychology of Money", "Psychology of Money: Timeless lessons"))
        #expect(OpenLibraryClient.titlesMatch("A Tale, of Two Cities!", "tale of two cities"))
        #expect(OpenLibraryClient.titlesMatch("one two three four five", "one two three four five six")) // 5/6 = 0.83
        #expect(!OpenLibraryClient.titlesMatch("one two three four", "one two three four five six"))
        #expect(!OpenLibraryClient.titlesMatch("Meditations", "Meditations on First Philosophy"))
        #expect(!OpenLibraryClient.titlesMatch("", "x"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["AUDIOAPP_LIVE_TESTS"] == "1"))
    func liveLookup() async {
        let r = await OpenLibraryClient().lookup(isbn: "9780857197689")
        #expect(r?.title == "The Psychology of Money")
    }
}

struct BookLookupTests {
    private func lookup(_ f: MockFetcher) -> BookLookup { BookLookup(client: OpenLibraryClient(fetcher: f)) }

    @Test func fillsFileNameTitleAndMissingAuthor() async {
        let m = BookMetadata(title: "psychology money final", titleSource: .fileName)
        let out = await lookup(MockFetcher(.ok(Canned.isbnHit))).improve(m, isbns: ["9780857197689"])
        #expect(out.title == "The Psychology of Money" && out.titleSource == .onlineLookup)
        #expect(out.author == "Morgan Housel" && out.authorSource == .onlineLookup)
        #expect(out.isbn == "9780857197689")
    }

    @Test func neverOverwritesGoodValues() async {
        let m = BookMetadata(title: "My Title", titleSource: .pdfInfo, author: "Me", authorSource: .titlePage)
        let out = await lookup(MockFetcher(.ok(Canned.isbnHit))).improve(m, isbns: ["9780857197689"])
        #expect(out.title == "My Title" && out.titleSource == .pdfInfo)
        #expect(out.author == "Me" && out.authorSource == .titlePage)
        #expect(out.isbn == "9780857197689")
    }

    @Test func titlePageTitleKeptButAuthorFilled() async {
        let m = BookMetadata(title: "Meditations", titleSource: .titlePage)
        let out = await lookup(MockFetcher(.ok(Canned.meditations))).improve(m, isbns: [])
        #expect(out.title == "Meditations" && out.titleSource == .titlePage)
        #expect(out.author == "Marcus Aurelius" && out.authorSource == .onlineLookup)
    }

    @Test func triesISBNsInOrderThenReportsMatchingOne() async {
        let f = MockFetcher(.ok(Canned.empty), .ok(Canned.isbnHit))
        let m = BookMetadata(title: "x", titleSource: .none)
        let out = await lookup(f).improve(m, isbns: ["9781402894626", "9780857197689"])
        #expect(out.isbn == "9780857197689")
        #expect(f.urls.count == 2)
    }

    @Test func failureLeavesMetadataAndKeepsFirstISBN() async {
        let m = BookMetadata(title: "x", titleSource: .fileName)
        let out = await lookup(MockFetcher(.fail)).improve(m, isbns: ["9780857197689"])
        #expect(out.title == "x" && out.titleSource == .fileName && out.author == nil)
        #expect(out.isbn == "9780857197689")
    }

    @Test func fallsBackToTitleSearchWhenISBNsMiss() async {
        let f = MockFetcher(.ok(Canned.empty), .ok(Canned.meditations))
        let m = BookMetadata(title: "Meditations", titleSource: .fileName)
        let out = await lookup(f).improve(m, isbns: ["9780857197689"])
        #expect(out.author == "Marcus Aurelius")
        #expect(out.isbn == "9780857197689")
    }
}
