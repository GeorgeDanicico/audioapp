import Foundation

/// Disk space one book takes: its finished audio and what the app keeps for it.
public struct BookStorageUsage: Sendable, Hashable {
    /// Finished chapter files (`.m4a`) in the output folder.
    public var audio: DiskUsage
    /// Everything in the book's folder in the app's container: stored PDF, document, plan, timings and cache.
    public var appData: DiskUsage
    /// Part of `appData`: paragraph audio of chapters still being rendered (removed once a chapter is written).
    public var renderCache: DiskUsage

    public init(audio: DiskUsage, appData: DiskUsage, renderCache: DiskUsage) {
        self.audio = audio
        self.appData = appData
        self.renderCache = renderCache
    }

    /// Reads sizes from disk; nothing is stored. `chapterFiles` are the finished files of the book's ready
    /// chapters. Does file I/O, so call it off the main actor.
    public static func measure(booksDirectory: URL, bookID: UUID, chapterFiles: some Sequence<URL>) -> BookStorageUsage {
        let store = RenderStore(booksDirectory: booksDirectory)
        return BookStorageUsage(audio: DiskUsage.measure(files: chapterFiles),
                                appData: DiskUsage.measure(store.bookDirectory(bookID)),
                                renderCache: DiskUsage.measure(store.cacheRoot(bookID)))
    }
}
