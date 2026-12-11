import FluidAudio
import Foundation

/// Owns the Kokoro-82M model: downloads it on first use (about 1 GB from Hugging Face, kept in
/// `Application Support/AudioApp/Models/Kokoro`), loads it once, and removes it on request.
/// One shared instance; every renderer and Settings use `KokoroEngine.shared`.
public actor KokoroEngine {
    public static let shared = KokoroEngine()

    public enum State: Sendable, Equatable {
        /// Not downloaded yet.
        case notInstalled
        /// Downloaded but not loaded in this launch.
        case installed
        /// Downloading (first time) or loading.
        case preparing
        /// Loaded and ready to speak.
        case ready
        case failed(String)
    }

    /// Approximate download size, for progress and Settings text.
    public static let expectedDownloadBytes: Int64 = 1_040_000_000

    public let directory: URL
    private var manager: KokoroAneManager?
    private var loading: Task<KokoroAneManager, any Error>?
    private var lastError: String?

    public init(directory: URL = KokoroEngine.defaultDirectory) {
        self.directory = directory
    }

    /// `Application Support/AudioApp/Models/Kokoro`.
    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AudioApp/Models/Kokoro", isDirectory: true)
    }

    /// Written after the first successful load, so Settings can tell "downloaded" without loading the model.
    private var markerURL: URL { directory.appendingPathComponent("installed.json") }

    public var state: State {
        if manager != nil { return .ready }
        if loading != nil { return .preparing }
        if let lastError { return .failed(lastError) }
        return FileManager.default.fileExists(atPath: markerURL.path) ? .installed : .notInstalled
    }

    /// Bytes on disk in the model folder (grows while downloading).
    public nonisolated func bytesOnDisk() -> Int64 {
        Self.folderSize(directory)
    }

    /// Downloads the model when missing, then loads it. Concurrent callers share one load.
    @discardableResult
    public func prepare() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        lastError = nil
        let directory = self.directory, markerURL = self.markerURL
        let task = Task { () throws -> KokoroAneManager in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let manager = KokoroAneManager(defaultVoice: KokoroVoices.packName(KokoroVoices.defaultIdentifier),
                                           directory: directory, version: .v3)
            try await manager.initialize()
            try? Data(#"{"model":"kokoro-82m-coreml","version":"v3"}"#.utf8).write(to: markerURL)
            return manager
        }
        loading = task
        do {
            let manager = try await task.value
            self.manager = manager
            loading = nil
            return manager
        } catch {
            loading = nil
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            throw error
        }
    }

    /// Unloads the model and deletes the downloaded files. A load in progress is waited for first.
    public func remove() async throws {
        if let loading { _ = try? await loading.value }
        if let manager { await manager.cleanup() }
        manager = nil
        lastError = nil
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
                                                          options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
