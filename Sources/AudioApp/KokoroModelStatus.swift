import Foundation
import Observation
import AudiobookCore

/// The Kokoro model's state for Settings: installed or not, download progress, size on disk.
/// Polls `KokoroEngine.shared` while a view shows it, because a render can start the download too.
@MainActor
@Observable
final class KokoroModelStatus {
    private(set) var state: KokoroEngine.State = .notInstalled
    private(set) var folder = KokoroDownload.FolderSize()
    private(set) var isRemoving = false

    @ObservationIgnored private let engine: KokoroEngine
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    init(engine: KokoroEngine = .shared) {
        self.engine = engine
    }

    /// 0..<1 while the model files download, else nil (compiling, or a load of an installed model).
    var downloadFraction: Double? {
        guard state == .preparing else { return nil }
        return KokoroDownload.fraction(downloaded: folder.downloaded)
    }

    var isAvailable: Bool { state == .ready || state == .installed }

    /// Refreshes every second while the calling view is on screen (use from `.task`).
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func refresh() async {
        state = await engine.state
        let engine = self.engine
        folder = await Task.detached(priority: .utility) { engine.folderSize() }.value
    }

    /// Downloads (first time) and loads the model.
    func download() {
        guard prepareTask == nil else { return }
        state = .preparing
        let engine = self.engine
        prepareTask = Task { [weak self] in
            _ = try? await engine.prepare()
            await self?.refresh()
            self?.prepareTask = nil
        }
    }

    func remove() {
        guard !isRemoving else { return }
        isRemoving = true
        let engine = self.engine
        Task { [weak self] in
            try? await engine.remove()
            await self?.refresh()
            self?.isRemoving = false
        }
    }
}
