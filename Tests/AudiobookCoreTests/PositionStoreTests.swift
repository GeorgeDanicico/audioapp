import Foundation
import Testing
@testable import AudiobookCore

@Suite("PositionStore")
struct PositionStoreTests {
    func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ps-\(UUID().uuidString)")
    }

    @Test("Round trip")
    func roundTrip() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PositionStore(booksDirectory: dir)
        let chapter = UUID()
        let state = BookPlaybackState(
            bookID: UUID(),
            position: PlaybackPosition(chapterID: chapter, sentenceIndex: 7, secondsIntoSentence: 1.5,
                                       savedAt: Date(timeIntervalSince1970: 1_000_000)),
            speed: 1.75, finishedChapterIDs: [chapter, UUID()], isFinished: true)
        try await store.save(state)
        #expect(await store.load(bookID: state.bookID) == state)
        // The file lives where the contract says.
        let file = dir.appendingPathComponent(state.bookID.uuidString).appendingPathComponent("position.json")
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Missing file loads nil")
    func missing() async {
        let dir = makeDirectory()
        #expect(await PositionStore(booksDirectory: dir).load(bookID: UUID()) == nil)
    }

    @Test("Corrupt file loads nil without throwing")
    func corrupt() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let folder = dir.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: folder.appendingPathComponent("position.json"))
        #expect(await PositionStore(booksDirectory: dir).load(bookID: id) == nil)
    }

    @Test("Saving again overwrites and leaves no temporary files")
    func overwriteAtomic() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PositionStore(booksDirectory: dir)
        let id = UUID()
        try await store.save(BookPlaybackState(bookID: id, speed: 1.0))
        try await store.save(BookPlaybackState(bookID: id, speed: 2.0))
        #expect(await store.load(bookID: id)?.speed == 2.0)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(id.uuidString).path)
        #expect(names == ["position.json"])
    }

    @Test("remove deletes the state and is harmless when there is none")
    func remove() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PositionStore(booksDirectory: dir)
        let id = UUID()
        await store.remove(bookID: id)
        try await store.save(BookPlaybackState(bookID: id))
        await store.remove(bookID: id)
        #expect(await store.load(bookID: id) == nil)
    }
}
