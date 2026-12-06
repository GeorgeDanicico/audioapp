import Testing
import Foundation
@testable import AudiobookCore

@Test func libraryRoundTrip() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let store = JSONLibraryStore(fileURL: url)
    let book = Book(title: "T", chapters: [Chapter(order: 0, title: "One", startPage: 0, endPage: 3)])
    try await store.saveBooks([book])
    let loaded = try await store.loadBooks()
    #expect(loaded.count == 1)
    #expect(loaded[0].chapters[0].kind == .body)
}

@Test func fixturesAreBundled() {
    for f in [Fixture.withOutline, .noOutline, .metadata] {
        #expect(FileManager.default.fileExists(atPath: f.url.path))
    }
}
