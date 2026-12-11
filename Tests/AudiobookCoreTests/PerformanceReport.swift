import CryptoKit
import Foundation
import Testing
@testable import AudiobookCore

/// Times the steps that load and detect a book, and cleans its chapters, on the books already imported on this Mac.
/// Read-only: nothing under the books folder is written, so it is safe on the real library.
///
/// Opt-in. Run it with (one line):
/// `AUDIOAPP_PERF_BOOKS="$HOME/Library/Containers/dev.audioapp.AudioApp/Data/Library/Application Support/AudioApp/Books" scripts/test.sh -c release -Xswiftc -enable-testing --filter PerformanceReport`
///
/// Every stored book (a subfolder whose name is a UUID) prints one `PERF` line per measurement, best of 3 runs:
/// document decode, `LayoutProfiler().profile`, `ChapterDetector.default.detect`, the same with `document.outline = nil`,
/// and cleaning every detected chapter with one profiled layout. Each book also prints two SHA-256 digests of sorted-key
/// JSON: one over both `DetectionResult`s (with and without bookmarks) and one over the cleaned chapters. Two runs on the
/// same books print the same digests; a changed digest means the output changed.
///
/// Books are named by the first 8 characters of their id. No titles or text are printed.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AUDIOAPP_PERF_BOOKS"] != nil))
struct PerformanceReport {
    @Test func report() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["AUDIOAPP_PERF_BOOKS"]!, isDirectory: true)
        let store = LibraryStore(booksDirectory: root)
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: [.skipsHiddenFiles])
        let ids = entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .sorted { $0.uuidString < $1.uuidString }
        print("PERF books=\(ids.count)")

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        for id in ids {
            let tag = String(id.uuidString.prefix(8))
            guard let loaded = try? bestOf3({ try store.loadDocument(for: id) }) else {
                print("PERF book=\(tag) skipped: document missing or unreadable")
                continue
            }
            let (document, decodeTime) = loaded
            print("PERF book=\(tag) decode ms=\(ms(decodeTime)) pages=\(document.pages.count)")

            let (layout, layoutTime) = bestOf3 { LayoutProfiler().profile(document) }
            print("PERF book=\(tag) layout ms=\(ms(layoutTime))")

            let (detection, detectTime) = bestOf3 { ChapterDetector.default.detect(document) }
            print("PERF book=\(tag) detect ms=\(ms(detectTime)) chapters=\(detection.chapters.count)")

            var withoutOutline = document
            withoutOutline.outline = nil
            let (detectionWithoutOutline, detectNoOutlineTime) = bestOf3 { ChapterDetector.default.detect(withoutOutline) }
            print("PERF book=\(tag) detect-no-outline ms=\(ms(detectNoOutlineTime)) chapters=\(detectionWithoutOutline.chapters.count)")

            // Built the way RenderQueue builds them: stable ids, so the ranges match the ones renders use.
            let chapters = detection.chapters.enumerated().map { index, detected in
                Chapter(order: index, detected: detected, id: detected.stableID(bookID: id))
            }
            let (cleaned, cleanTime) = bestOf3 {
                chapters.map { chapter in
                    TextCleaner.clean(document: document, range: chapter.range, layout: layout,
                                      isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)
                }
            }
            print("PERF book=\(tag) clean-all ms=\(ms(cleanTime)) chapters=\(cleaned.count)")

            let detectionDigest = try Self.digest(encoder.encode([detection, detectionWithoutOutline]))
            let cleanedDigest = try Self.digest(encoder.encode(cleaned))
            print("PERF book=\(tag) digest detection=\(detectionDigest)")
            print("PERF book=\(tag) digest cleaned=\(cleanedDigest)")
        }
    }

    // MARK: Helpers

    /// Runs `body` three times and returns the last result with the fastest run's time.
    private func bestOf3<T>(_ body: () throws -> T) rethrows -> (T, Duration) {
        let clock = ContinuousClock()
        var best: Duration?
        var result: T?
        for _ in 0..<3 {
            let start = clock.now
            let value = try body()
            let elapsed = start.duration(to: clock.now)
            best = min(best ?? elapsed, elapsed)
            result = value
        }
        return (result!, best!)
    }

    /// Milliseconds with one decimal, e.g. `12.3`.
    private func ms(_ duration: Duration) -> String {
        let parts = duration.components
        let milliseconds = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        return String(format: "%.1f", milliseconds)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", Int($0)) }.joined()
    }
}
