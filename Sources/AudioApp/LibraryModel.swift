import AppKit
import ImageIO
import Observation
import OSLog
import UniformTypeIdentifiers
import AudiobookCore

private let log = Logger(category: "library")

/// A message waiting to be shown to the user.
struct LibraryAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    /// Set for duplicates: the book that is already in the library.
    var existingBookID: UUID?
}

/// Chapter detection for one book.
enum DetectionState {
    case running
    case done(DetectionResult)
    case failed(String)
}

/// Top-level pages of the main window.
enum AppSection: Hashable {
    case library
    case settings
}

/// App-side state of the library: the imported books, the import queue and alerts.
@MainActor
@Observable
final class LibraryModel {
    private(set) var books: [LibraryBook] = []
    /// Page shown in the main window.
    var section: AppSection = .library
    /// Navigation path of the library page (book ids); the last one is shown.
    var path: [UUID] = []
    /// File currently being ingested, nil when idle.
    private(set) var importingFileName: String?
    private(set) var waitingCount = 0
    private(set) var alerts: [LibraryAlert] = []

    let store: LibraryStore
    /// Called (and awaited) before a removed book's files are deleted, so its render can be cancelled first.
    var onBookRemoved: (UUID) async -> Void = { _ in }
    /// Detection results, in memory only: detection is re-run once per launch and book.
    private(set) var detections: [UUID: DetectionState] = [:]
    /// Include/exclude choices that differ from the kind-based default, by chapter index. In memory only.
    private var inclusionOverrides: [UUID: [Int: Bool]] = [:]
    private var queue: [URL] = []
    /// Caches filled while views draw, so not observed: a write during `body` would redraw every reader again.
    @ObservationIgnored private var covers: [UUID: NSImage] = [:]
    /// Cover decodes in flight, so simultaneous requests for one book share a single load.
    @ObservationIgnored private var coverLoads: [UUID: Task<CGImage?, Never>] = [:]
    @ObservationIgnored private var chapterIDCache: [UUID: [UUID]] = [:]
    /// The last book document loaded for a detail page, so reopening it skips decoding the whole JSON again.
    @ObservationIgnored private var lastDocument: (id: UUID, document: ExtractedDocument)?

    init(store: LibraryStore = LibraryStore()) {
        self.store = store
        load()
    }

    func book(_ id: UUID) -> LibraryBook? { books.first { $0.id == id } }

    /// Opens a book's detail page.
    func show(_ id: UUID) {
        section = .library
        path = [id]
    }

    func cover(for id: UUID) -> NSImage? {
        if let image = covers[id] { return image }
        guard let image = NSImage(contentsOf: store.coverURL(for: id)) else { return nil }
        covers[id] = image
        return image
    }

    /// The cover if it is already loaded; never touches the disk.
    func cachedCover(for id: UUID) -> NSImage? { covers[id] }

    /// The cover, read and decoded off the main actor. Nil when the file is missing or unreadable,
    /// or when the book was removed while loading.
    func loadCover(for id: UUID) async -> NSImage? {
        if let image = covers[id] { return image }
        let load: Task<CGImage?, Never>
        if let running = coverLoads[id] {
            load = running
        } else {
            guard books.contains(where: { $0.id == id }) else { return nil }
            let url = store.coverURL(for: id)
            load = Task.detached(priority: .userInitiated) { Self.decodeCover(at: url) }
            coverLoads[id] = load
        }
        let cgImage = await load.value
        // Every waiter gets here; the first one finishes the load and the rest find the cache filled.
        if coverLoads[id] == load { coverLoads[id] = nil }
        if let image = covers[id] { return image }
        guard let cgImage, books.contains(where: { $0.id == id }) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        covers[id] = image
        return image
    }

    private nonisolated static func decodeCover(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Stable chapter ids for a detection result, computed once per book (one SHA-256 per chapter).
    func chapterIDs(for id: UUID, result: DetectionResult) -> [UUID] {
        if let ids = chapterIDCache[id], ids.count == result.chapters.count { return ids }
        let ids = result.chapterIDs(bookID: id)
        chapterIDCache[id] = ids
        return ids
    }

    func cachedDocument(for id: UUID) -> ExtractedDocument? {
        lastDocument?.id == id ? lastDocument?.document : nil
    }

    func cacheDocument(_ document: ExtractedDocument, for id: UUID) {
        lastDocument = (id, document)
    }

    // MARK: - Import

    /// Shows an open panel for PDFs and imports the chosen files.
    func showImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.message = "Choose PDF books to import."
        guard panel.runModal() == .OK else { return }
        importFiles(panel.urls)
    }

    /// Queues files and ingests them one at a time, so duplicate detection also
    /// works within one batch. Returns false if none of the URLs is a PDF.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Bool {
        let pdfs = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else {
            alerts.append(LibraryAlert(title: "Not a PDF", message: "Only PDF files can be imported."))
            return false
        }
        queue.append(contentsOf: pdfs)
        waitingCount = queue.count
        if importingFileName == nil { runQueue() }
        return true
    }

    private func runQueue() {
        guard !queue.isEmpty else {
            importingFileName = nil
            return
        }
        let url = queue.removeFirst()
        waitingCount = queue.count
        importingFileName = url.lastPathComponent
        let store = store
        let hashes = Dictionary(books.map { ($0.sha256, $0.id) }, uniquingKeysWith: { first, _ in first })
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Self.ingest(url, store: store, knownHashes: hashes) }
            }.value
            finishImport(of: url, result)
            runQueue()
        }
    }

    private nonisolated static func ingest(_ url: URL, store: LibraryStore,
                                           knownHashes: [String: UUID]) throws -> LibraryBook {
        let started = ContinuousClock.now
        let ingested = try PDFIngestor(importer: BookImporter(booksDirectory: store.booksDirectory))
            .ingest(url, knownHashes: knownHashes)
        let elapsed = (ContinuousClock.now - started) / .seconds(1)
        let id = ingested.file.bookID
        do {
            try store.saveFiles(for: id, coverPNG: ingested.coverPNG)
        } catch {
            try? store.removeFiles(for: id)
            throw error
        }
        return LibraryBook(id: id, sha256: ingested.file.sha256, originalFileName: url.lastPathComponent,
                           metadata: ingested.metadata, isbns: ingested.isbns,
                           pageCount: ingested.document.pages.count,
                           bodyFontSize: ingested.document.bodyFontSize,
                           extractionSeconds: elapsed)
    }

    private func finishImport(of url: URL, _ result: Result<LibraryBook, any Error>) {
        let name = url.lastPathComponent
        switch result {
        case .success(let book):
            books.append(book)
            save()
            ensureDetection(for: book.id)
            log.notice("Imported \(name, privacy: .public): \(book.pageCount) pages, body \(book.bodyFontSize) pt, \(book.extractionSeconds) s")
        case .failure(let error):
            log.error("Import of \(name, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            alerts.append(alert(for: error, fileName: name))
        }
    }

    private func alert(for error: any Error, fileName: String) -> LibraryAlert {
        guard let ingestError = error as? IngestError else {
            return LibraryAlert(title: "Import failed", message: "“\(fileName)”: \(error.localizedDescription)")
        }
        switch ingestError {
        case .unreadable:
            return LibraryAlert(title: "Cannot read this file",
                                message: "“\(fileName)” is missing, damaged or not a PDF.")
        case .needsPassword:
            return LibraryAlert(title: "Password required",
                                message: "“\(fileName)” needs a password to open. Password-protected PDFs are not supported.")
        case .scanned:
            return LibraryAlert(title: "Scanned PDF",
                                message: "“\(fileName)” has almost no text, so it is probably a scanned book. Scanned books need OCR, which is not supported yet.")
        case .duplicate(let id):
            let title = book(id)?.metadata.title ?? "another book"
            return LibraryAlert(title: "Already in the library",
                                message: "“\(fileName)” is the same file as “\(title)”.",
                                existingBookID: id)
        }
    }

    func dismissCurrentAlert() {
        if !alerts.isEmpty { alerts.removeFirst() }
    }

    // MARK: - Chapter detection

    /// Runs `ChapterDetector.default` off the main thread unless a result or a run already exists.
    func ensureDetection(for id: UUID) {
        guard detections[id] == nil else { return }
        detections[id] = .running
        let store = store
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let document = try store.loadDocumentForDetection(for: id)
                    return ChapterDetector.default.detect(document)
                }
            }.value
            guard books.contains(where: { $0.id == id }) else { return }
            switch result {
            case .success(let detection):
                detections[id] = .done(detection)
                log.notice("Detected \(detection.chapters.count) chapters by \(detection.method.rawValue, privacy: .public)")
            case .failure(let error):
                log.error("Detection failed: \(String(describing: error), privacy: .public)")
                detections[id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Whether a chapter is included: the user's choice, else the kind-based default (front and back excluded).
    func isIncluded(_ chapter: DetectedChapter, at index: Int, in id: UUID) -> Bool {
        inclusionOverrides[id]?[index] ?? (chapter.kind == .body)
    }

    func setIncluded(_ included: Bool, chapter: DetectedChapter, at index: Int, in id: UUID) {
        if included == (chapter.kind == .body) {
            inclusionOverrides[id]?[index] = nil
        } else {
            inclusionOverrides[id, default: [:]][index] = included
        }
    }

    // MARK: - Changes

    func updateMetadata(_ metadata: BookMetadata, for id: UUID) {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return }
        books[index].metadata = metadata
        save()
    }

    /// Removes the book and everything the app keeps for it. Its finished audio goes to the Trash when
    /// `trashingAudio` is set, else it stays. The original PDF is untouched.
    func remove(_ id: UUID, trashingAudio: Bool) {
        path.removeAll { $0 == id }
        books.removeAll { $0.id == id }
        covers[id] = nil
        coverLoads[id]?.cancel()
        coverLoads[id] = nil
        chapterIDCache[id] = nil
        if lastDocument?.id == id { lastDocument = nil }
        detections[id] = nil
        inclusionOverrides[id] = nil
        save()
        Task {
            await onBookRemoved(id)
            if trashingAudio {
                for url in store.audioItems(for: id) {
                    do {
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    } catch {
                        alerts.append(LibraryAlert(title: "Could not move the audio to the Trash",
                                                   message: "\(url.path): \(error.localizedDescription)"))
                    }
                }
            }
            do {
                try store.removeFiles(for: id)
            } catch {
                alerts.append(LibraryAlert(title: "Could not delete files", message: error.localizedDescription))
            }
        }
    }

    // MARK: - Persistence

    private func load() {
        do {
            books = try store.loadBooks()
        } catch {
            log.error("Library load failed: \(String(describing: error), privacy: .public)")
            let backup = try? store.setAsideLibraryFile()
            alerts.append(LibraryAlert(
                title: "Library could not be read",
                message: backup.map { "The old file was kept as \($0.lastPathComponent)." } ?? error.localizedDescription))
        }
    }

    private func save() {
        do {
            try store.saveBooks(books)
        } catch {
            alerts.append(LibraryAlert(title: "Library could not be saved", message: error.localizedDescription))
        }
    }
}
