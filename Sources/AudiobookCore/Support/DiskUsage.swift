import Foundation

/// Space taken on disk by files, as Finder counts it (allocated size, so small files count as whole blocks).
public struct DiskUsage: Sendable, Hashable {
    public var bytes: Int64
    /// Regular files counted.
    public var files: Int

    public init(bytes: Int64 = 0, files: Int = 0) {
        self.bytes = bytes
        self.files = files
    }

    public static let zero = DiskUsage()

    /// Every regular file under `folder`, hidden ones included. Zero when the folder is missing.
    public static func measure(_ folder: URL) -> DiskUsage {
        var total = DiskUsage.zero
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
            return total
        }
        for case let url as URL in items {
            total.add(url)
        }
        return total
    }

    /// The given files; missing files and folders are skipped. A file listed twice counts once.
    public static func measure(files: some Sequence<URL>) -> DiskUsage {
        var total = DiskUsage.zero
        for url in Set(files.map(\.standardizedFileURL)) {
            total.add(url)
        }
        return total
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]

    private mutating func add(_ url: URL) {
        guard let values = try? url.resourceValues(forKeys: Self.keys), values.isRegularFile == true else { return }
        bytes += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        files += 1
    }
}
