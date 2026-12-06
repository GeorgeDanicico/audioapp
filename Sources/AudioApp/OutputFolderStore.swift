import AppKit
import Observation

/// Persists the user's chosen output folder as a security-scoped bookmark and
/// keeps access to it open for the lifetime of the app.
@MainActor
@Observable
final class OutputFolderStore {
    private static let defaultsKey = "outputFolderBookmark"

    private(set) var folderURL: URL?
    var needsOnboarding: Bool { folderURL == nil }
    private var accessedURL: URL?

    init() { resolve() }

    /// Resolves the saved bookmark (if any), re-saving it when stale.
    func resolve() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey) else { return }
        var isStale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            if isStale { try save(url) }
            startAccess(url)
            folderURL = url
        } catch {
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
            folderURL = nil
        }
    }

    /// Shows an NSOpenPanel and stores the result. Returns true if a folder was chosen.
    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where audiobooks will be saved."
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Audiobooks", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try save(url)
            startAccess(url)
            folderURL = url
            return true
        } catch {
            return false
        }
    }

    private func save(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    private func startAccess(_ url: URL) {
        accessedURL?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        accessedURL = url
    }
}
