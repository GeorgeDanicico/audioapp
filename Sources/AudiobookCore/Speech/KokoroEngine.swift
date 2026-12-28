import FluidAudio
import Foundation

/// Owns the Kokoro-82M model: downloads it on first use from Hugging Face (`KokoroDownload` has the size), keeps it in
/// `Application Support/AudioApp/Models/Kokoro`, loads it once, and removes it on request.
/// One shared instance; every renderer and Settings use `KokoroEngine.shared`.
public actor KokoroEngine {
    public static let shared = KokoroEngine()

    /// Part of every Kokoro chapter's render key. Bump it whenever the engine's output changes (its settings,
    /// `KokoroPronunciations`), so chapters rendered before are rendered again.
    /// 1: full-precision vocoder and the pronunciation table.
    /// 2: plurals derived from their singular ("utilities", "quantities").
    /// 3: short sentences spoken together (`KokoroRenderer.groups`), in one pass (`.packed`); "liv"/"livs".
    /// 4: sentences with no letter or number are left out instead of failing the chapter; so are lone superscripts
    /// and modifier letters, and circled and other compatibility characters are said as plain ones.
    public static let version = 4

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

    /// Size of the model folder (grows while downloading, and again when Core ML compiles the model).
    public nonisolated func folderSize() -> KokoroDownload.FolderSize {
        KokoroDownload.measure(directory)
    }

    /// Bytes on disk in the model folder.
    public nonisolated func bytesOnDisk() -> Int64 { folderSize().onDisk }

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
                                           directory: directory, version: .v3,
                                           // The fp16 vocoder makes the first second of long sentences sound
                                           // robotic on M5-class chips (FluidAudio #1135). Costs about 2x
                                           // vocoder time on long sentences only.
                                           vocoderPrecision: .float32)
            try await manager.initialize()
            // The default renders the first sentence of a call alone; a group of short sentences
            // (`KokoroRenderer.groups`) must be one pass to be said with connected intonation.
            await manager.setChunkPolicy(.packed)
            // The table wins over a derived plural.
            let derived = KokoroPronunciations.derivedPlurals(
                lexiconAt: KokoroPronunciations.lexiconURL(in: directory)) ?? [:]
            await manager.setEnglishCustomLexicon(derived.merging(KokoroPronunciations.english) { _, own in own })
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
}
