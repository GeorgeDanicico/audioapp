import Testing
import Foundation
import PDFKit
@testable import AudiobookCore

/// Prints what ingest makes of real books. Real PDFs are copyrighted and never committed:
/// run with `AUDIOAPP_REAL_BOOKS="/path/a.pdf:/path/b.pdf" scripts/test.sh --filter RealBookReport`.
///
/// Env vars: `AUDIOAPP_REAL_BOOKS` (colon-separated PDFs), `AUDIOAPP_PAGES` ("a-b", default 0-7) and
/// `AUDIOAPP_LINES` (lines per page, default 12) for the raw page dump, `AUDIOAPP_COVER_DIR` to also write the cover PNG there (failures are only logged), `AUDIOAPP_CONTENTS_ONLY=1` to also print what the printed contents alone would give, `AUDIOAPP_WRITE_EXPECTED=1` to write
/// `<book>.expected.draft.json` next to the PDF (otherwise the draft is only printed to the log).
///
/// Cleanup section (Milestone 1.3, task 12): after detection, every body chapter is cleaned (with the detected title as
/// `fallbackTitle`) and gets one line (title, `stats.summary`, warning count). One chapter per book is shown in detail: `AUDIOAPP_CLEAN_CHAPTER=<substring
/// of the title>` picks it (default: the first body chapter with at least 1500 words). The detail has all warnings, every
/// removed line (page, reason, text), the first 3 paragraphs, the longest chunk and the paragraph/sentence counts.
/// If `<book>.<chapter-slug>.expected.txt` sits next to the PDF (paragraphs separated by blank lines, no title), the
/// cleaned paragraphs are compared with it (first differing pair is printed) and a mismatch is an Issue. Otherwise
/// the cleaned chapter is written to `<book>.<chapter-slug>.cleaned.txt` next to the PDF: check it by hand and rename it to `.expected.txt`.
/// `AUDIOAPP_PRINT_SENTENCES=1` also prints every sentence of that chapter (chunk cuts marked) and each line that had
/// footnote markers (raw and kept text), to review sentence splits and marker removal.
/// `AUDIOAPP_SKIP_CLEANUP=1` skips the whole section.
///
/// Listening check: `AUDIOAPP_RENDER_CLEANED=1` also renders the chosen chapter to `<book>.<chapter-slug>.m4a` next to
/// the PDF, by running the speech spike (`Spikes/SpeechSpike`, release build, first run compiles it; `SpeechRenderer` in
/// the library is still a stub). Example:
/// `AUDIOAPP_RENDER_CLEANED=1 AUDIOAPP_CLEAN_CHAPTER="Chapter 1" AUDIOAPP_REAL_BOOKS=/path/book.pdf scripts/test.sh --filter RealBookReport`
/// Speech settings for that render: `AUDIOAPP_VOICE` (voice identifier), `AUDIOAPP_SPEECH_RATE` (0...1, system default 0.5),
/// `AUDIOAPP_PARAGRAPH_PAUSE` and `AUDIOAPP_HEADING_PAUSE` (seconds, defaults 0.4 and 0.8), `AUDIOAPP_SENTENCE_PAUSE` (seconds between sentences, default 0).
///
/// If `<book>.expected.json` sits next to the PDF, detection is compared with it (see `ExpectedChapters.swift`)
/// and a mismatch not listed in its `knownIssues` is recorded as an Issue.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AUDIOAPP_REAL_BOOKS"] != nil))
struct RealBookReport {
    @Test func report() throws {
        let paths = ProcessInfo.processInfo.environment["AUDIOAPP_REAL_BOOKS"]!.split(separator: ":").map(String.init)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("realbooks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let ingestor = PDFIngestor(importer: BookImporter(booksDirectory: dir))
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let start = Date()
            let book = try ingestor.ingest(url)
            let secs = Date().timeIntervalSince(start)
            let pages = book.document.pages
            var out = "\n===== \(url.lastPathComponent)\n"
            out += "time \(String(format: "%.2f", secs)) s, pages \(pages.count), lines \(pages.reduce(0) { $0 + $1.lines.count }), body \(book.document.bodyFontSize) pt\n"
            out += "title [\(book.metadata.titleSource)] \(book.metadata.title)\n"
            out += "author [\(book.metadata.authorSource)] \(book.metadata.author ?? "nil")\n"
            out += "isbns \(book.isbns)\n"
            if let doc = PDFDocument(url: url), let root = doc.outlineRoot {
                var entries: [String] = []
                func walk(_ o: PDFOutline, _ d: Int) { for i in 0..<o.numberOfChildren { let c = o.child(at: i)!
                    entries.append(String(repeating: " ", count: d*2) + (c.label ?? "?") + " -> p" + (c.destination?.page.map { String(doc.index(for: $0)) } ?? "?")); walk(c, d+1) } }
                walk(root, 0)
                out += "outline \(entries.count) entries:\n" + entries.joined(separator: "\n") + "\n"
            } else { out += "outline: none\n" }
            out += "cover \(book.coverPNG?.count ?? 0) bytes\n"
            if let png = book.coverPNG, let dir = ProcessInfo.processInfo.environment["AUDIOAPP_COVER_DIR"] {
                let name = "cover-\(url.deletingPathExtension().lastPathComponent.prefix(20)).png"
                do { try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name)) }
                catch { out += "cover not written: \(error.localizedDescription)\n" }
            }
            let range = ProcessInfo.processInfo.environment["AUDIOAPP_PAGES"].flatMap { r -> ClosedRange<Int>? in
                let a = r.split(separator: "-").compactMap { Int($0) }; return a.count == 2 ? a[0]...a[1] : nil } ?? 0...7
            for p in pages where range.contains(p.pageIndex) {
                out += "--- page \(p.pageIndex) (\(Int(p.width))x\(Int(p.height)))\n"
                for l in p.lines.prefix(Int(ProcessInfo.processInfo.environment["AUDIOAPP_LINES"] ?? "12") ?? 12) {
                    let b = l.bounds.map { "y=\(Int($0.minY)) x=\(Int($0.minX))" } ?? "no-bounds"
                    out += String(format: "  %5.1f%@ %@ | %@%@\n", l.fontSize, l.isBold ? "B" : " ", b, Self.visible(String(l.text.prefix(70))),
                                  l.removedFootnoteMarkers.isEmpty ? "" : "  [fn \(l.removedFootnoteMarkers)]")
                }
            }
            // Font size histogram
            var hist: [Double: Int] = [:]
            for p in pages { for l in p.lines { hist[(l.fontSize * 2).rounded() / 2, default: 0] += l.text.count } }
            out += "sizes: " + hist.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key)pt:\($0.value)" }.joined(separator: " ") + "\n"
            let fns = pages.flatMap { $0.lines }.filter { !$0.removedFootnoteMarkers.isEmpty }
            out += "footnote markers removed: \(fns.count); samples: " + fns.prefix(5).map { "\($0.text.prefix(40))[\($0.removedFootnoteMarkers)]" }.joined(separator: " / ") + "\n"
            print(out)

            let result = ChapterDetector.default.detect(book.document)
            print(Self.format(result, document: book.document, name: url.lastPathComponent))
            if ProcessInfo.processInfo.environment["AUDIOAPP_CONTENTS_ONLY"] == "1" {
                // Diagnostic: what the printed contents alone would give (bookmarks ignored). Not compared.
                let located = TOCLocator().locate(in: book.document)
                let entries = located.map { TOCParser.parse(document: book.document, tocPages: $0) } ?? []
                print("(contents strategy only) located \(located.map { "\($0)" } ?? "nil"), \(entries.count) entries:")
                for e in entries { print("  L\(e.level) \(e.printedLabel ?? "-") | \(Self.visible(e.title))") }
                let tocOnly = ChapterDetector(strategies: [TOCStrategy(), FixedChunkStrategy()]).detect(book.document)
                print("(contents strategy only, bookmarks ignored)" + Self.format(tocOnly, document: book.document, name: url.lastPathComponent))
                let expectedURL = url.deletingPathExtension().appendingPathExtension("expected.json")
                if let expected = try? ExpectedBook.load(expectedURL) {
                    print("(contents strategy only)" + Self.format(ChapterComparison.compare(expected: expected, actual: tocOnly),
                                                                   name: url.lastPathComponent))
                }
            }
            if ProcessInfo.processInfo.environment["AUDIOAPP_SKIP_CLEANUP"] != "1" {
                Self.cleanupSection(url: url, document: book.document, result: result)
            }
            let draft = ExpectedBook(draftFrom: result)
            let expectedURL = url.deletingPathExtension().appendingPathExtension("expected.json")
            if FileManager.default.fileExists(atPath: expectedURL.path) {
                let expected = try ExpectedBook.load(expectedURL)
                let cmp = ChapterComparison.compare(expected: expected, actual: result)
                print(Self.format(cmp, name: url.lastPathComponent))
                for d in cmp.failures { Issue.record("\(url.lastPathComponent): \(d.description)") }
            } else {
                print("(no \(expectedURL.lastPathComponent) next to the PDF: not compared)")
            }
            if ProcessInfo.processInfo.environment["AUDIOAPP_WRITE_EXPECTED"] == "1" {
                let draftURL = url.deletingPathExtension().appendingPathExtension("expected.draft.json")
                try draft.draftJSON().write(to: draftURL, atomically: true, encoding: .utf8)
                print("wrote draft expected file: \(draftURL.path)")
            } else {
                print("--- draft expected JSON (set AUDIOAPP_WRITE_EXPECTED=1 to write it next to the PDF)\n\((try? draft.draftJSON()) ?? "?")")
            }
        }
    }

    // MARK: Cleanup

    static func slug(_ s: String) -> String {
        let t = s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        let parts = t.split(separator: "-", omittingEmptySubsequences: true)
        return String(parts.joined(separator: "-").prefix(60))
    }

    static func cleanupSection(url: URL, document: ExtractedDocument, result: DetectionResult) {
        let env = ProcessInfo.processInfo.environment
        let layout = LayoutProfiler().profile(document)
        let body = result.chapters.enumerated().filter { $0.element.kind == .body }
        var out = "\n----- cleanup: \(url.lastPathComponent) (\(body.count) body chapters)\n"
        var cleaned: [Int: CleanedChapter] = [:]
        for (i, c) in body {
            let range = ChapterRange(chapterID: UUID(), start: c.start, end: c.end, headingLines: c.headingLines)
            let ch = TextCleaner.clean(document: document, range: range, layout: layout, language: "en", fallbackTitle: c.title)
            cleaned[i] = ch
            out += String(format: "%3d  %@  | %@  | %d warnings | p%d-p%d, %d words\n", i,
                          String(c.title.prefix(40)).padding(toLength: 40, withPad: " ", startingAt: 0),
                          ch.stats.summary, ch.warnings.count, c.start.pageIndex + 1, c.end.pageIndex + 1, c.wordCount)
            if ch.title != c.title { out += "       cleaned title differs: \"\(visible(ch.title))\"\n" }
        }
        print(out)

        let want = env["AUDIOAPP_CLEAN_CHAPTER"]?.lowercased()
        let chosen = body.first { entry in
            if let want, !want.isEmpty { return entry.element.title.lowercased().contains(want) }
            return entry.element.wordCount >= 1500
        }
        guard let (idx, chapter) = chosen, let ch = cleaned[idx] else {
            print("(no chapter chosen for detail: set AUDIOAPP_CLEAN_CHAPTER to a substring of a body chapter title)")
            return
        }
        var d = "\n----- cleanup detail: chapter \(idx) \"\(visible(chapter.title))\" (cleaned title \"\(visible(ch.title))\"), pages \(chapter.start.pageIndex + 1)-\(chapter.end.pageIndex + 1)\n"
        d += "stats: \(ch.stats.summary)\n"
        d += "paragraphs \(ch.paragraphs.count), sentences \(ch.stats.sentences), chunks \(ch.stats.chunks)\n"
        d += "warnings (\(ch.warnings.count)):\n" + ch.warnings.map { "  \(visible($0))\n" }.joined()
        d += "removed lines (\(ch.removed.count)):\n"
        for r in ch.removed { d += "  p\(r.position.pageIndex + 1) l\(r.position.lineIndex) \(r.reason.rawValue): \(visible(r.text))\n" }
        d += "first paragraphs:\n"
        for (k, p) in ch.paragraphs.prefix(3).enumerated() {
            d += "  [\(k)]\(p.isHeading ? " (heading)" : "") \(visible(p.text))\n"
        }
        let chunks = ch.paragraphs.flatMap(\.sentences).flatMap(\.chunks)
        if let longest = chunks.max(by: { $0.count < $1.count }) {
            d += "longest chunk (\(longest.count) chars): \(visible(longest))\n"
        }
        print(d)

        if env["AUDIOAPP_PRINT_SENTENCES"] == "1" {
            // Review aid: every sentence on its own line, chunk cuts shown as " ‖ ", paragraphs separated by a blank
            // line, then every line whose footnote markers were removed (raw text, then what was kept).
            var s = "sentences of chapter \(idx) (chunk cuts shown as \" ‖ \"):\n"
            for p in ch.paragraphs {
                for sentence in p.sentences { s += "  #\(sentence.index) \(visible(sentence.chunks.joined(separator: " ‖ ")))\n" }
                s += "\n"
            }
            s += "footnote markers in chapter \(idx):\n"
            var page = chapter.start.pageIndex
            while page <= chapter.end.pageIndex, page < document.pages.count {
                for l in document.pages[page].lines {
                    let superscripts = l.text.unicodeScalars.contains { "⁰¹²³⁴⁵⁶⁷⁸⁹".unicodeScalars.contains($0) }
                    guard !l.removedFootnoteMarkers.isEmpty || superscripts else { continue }
                    s += "  p\(page + 1) \(l.removedFootnoteMarkers) raw: \(visible(l.rawText))\n      kept: \(visible(l.text))\n"
                }
                page += 1
            }
            print(s)
        }

        let stem = url.deletingPathExtension()
        let base = stem.lastPathComponent + "." + slug(chapter.title)
        let dir = url.deletingLastPathComponent()
        let expectedURL = dir.appendingPathComponent(base + ".expected.txt")
        let texts = ch.paragraphs.map(\.text)
        if let raw = try? String(contentsOf: expectedURL, encoding: .utf8) {
            let expected = raw.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if expected == texts {
                print("cleanup comparison with \(expectedURL.lastPathComponent): PASS (\(texts.count) paragraphs)")
            } else {
                let n = min(expected.count, texts.count)
                let firstDiff = (0..<n).first { expected[$0] != texts[$0] } ?? n
                var m = "cleanup comparison with \(expectedURL.lastPathComponent): FAIL, expected \(expected.count) paragraphs, got \(texts.count); first difference at paragraph \(firstDiff)\n"
                m += "  expected: \(firstDiff < expected.count ? visible(expected[firstDiff]) : "<none>")\n"
                m += "  actual:   \(firstDiff < texts.count ? visible(texts[firstDiff]) : "<none>")\n"
                print(m)
                Issue.record("\(expectedURL.lastPathComponent): cleaned chapter differs from expected at paragraph \(firstDiff)")
            }
        } else {
            let cleanedURL = dir.appendingPathComponent(base + ".cleaned.txt")
            do {
                try (texts.joined(separator: "\n\n") + "\n").write(to: cleanedURL, atomically: true, encoding: .utf8)
                print("no \(expectedURL.lastPathComponent): wrote \(cleanedURL.path)\n(check it by hand, then rename it to .expected.txt)")
            } catch { print("could not write \(cleanedURL.path): \(error.localizedDescription)") }
        }

        if env["AUDIOAPP_RENDER_CLEANED"] == "1" {
            renderM4A(title: ch.title, paragraphs: texts, to: dir.appendingPathComponent(base + ".m4a"))
        }
    }

    /// Runs the speech spike (`swift run -c release` in `Spikes/SpeechSpike`) on the paragraphs and moves its output next to the PDF.
    static func renderM4A(title: String, paragraphs: [String], to destination: URL) {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID())")
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let textURL = work.appendingPathComponent("chapter.txt")
            let all = ([title] + paragraphs).joined(separator: "\n\n")
            try all.write(to: textURL, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = ["swift", "run", "-c", "release", "--package-path", repo.appendingPathComponent("Spikes/SpeechSpike").path,
                           "SpeechSpike", "render", "--text-file", textURL.path, "--output", "chapter", "--no-metadata"]
            // Optional speech settings passed through to the spike.
            let env = ProcessInfo.processInfo.environment
            for (key, flag) in [("AUDIOAPP_VOICE", "--voice"), ("AUDIOAPP_SPEECH_RATE", "--rate"),
                                ("AUDIOAPP_PARAGRAPH_PAUSE", "--paragraph-pause"), ("AUDIOAPP_HEADING_PAUSE", "--heading-pause"),
                                ("AUDIOAPP_SENTENCE_PAUSE", "--sentence-pause")] {
                if let v = env[key], !v.isEmpty { p.arguments! += [flag, v] }
            }
            p.currentDirectoryURL = work   // the spike writes ./output/<name>.m4a
            try p.run()
            p.waitUntilExit()
            let produced = work.appendingPathComponent("output/chapter.m4a")
            guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: produced.path) else {
                print("render failed (exit \(p.terminationStatus))"); return
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: produced, to: destination)
            print("rendered \(destination.path)")
        } catch { print("render failed: \(error.localizedDescription)") }
    }

    /// Control characters (PDFKit gives U+0000 for some ligature glyphs) cut `String(format:)` output short,
    /// so they are shown as "<U+0000>".
    static func visible(_ s: String) -> String {
        s.unicodeScalars.map { $0.properties.generalCategory == .control ? String(format: "<U+%04X>", $0.value) : String($0) }.joined()
    }

    static func format(_ r: DetectionResult, document: ExtractedDocument, name: String) -> String {
        var out = "\n----- detection: \(name)\n"
        out += "method \(r.method.rawValue), tocPages \(r.tocPages), pageOffset \(r.pageOffset.map(String.init) ?? "nil"), chapters \(r.chapters.count)\n"
        for w in r.warnings { out += "warning: \(w)\n" }
        let titleWidth = min(40, r.chapters.map { $0.title.count }.max() ?? 0)
        for (i, c) in r.chapters.enumerated() {
            let printed = r.pageOffset.map { " (p\(c.start.pageIndex - $0))" } ?? ""
            let excl = KindClassifier.isExcludedByDefault(c.kind) ? " excluded" : ""
            let title = String(c.title.prefix(titleWidth)).padding(toLength: titleWidth, withPad: " ", startingAt: 0)
            let mins = String(format: "%.1f", c.estimatedSeconds / 60)
            out += String(format: "%3d  %@  %@%@  start %d:%d%@  end %d:%d  head %d  %@  %5d words  %6@ min  | %@\n",
                          i, title, c.kind.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0), excl.padding(toLength: 9, withPad: " ", startingAt: 0),
                          c.start.pageIndex, c.start.lineIndex, printed, c.end.pageIndex, c.end.lineIndex,
                          c.headingLines, c.match.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0),
                          c.wordCount, mins as NSString, String(c.preview.prefix(60)))
        }
        return out
    }

    static func format(_ c: ChapterComparison, name: String) -> String {
        var out = "----- comparison with expected: \(name)\n"
        for d in c.failures { out += "FAIL  \(d.description)\n" }
        for d in c.known { out += "known \(d.description)\n" }
        out += c.passed ? "PASS (\(c.known.count) known issue diffs)\n" : "FAIL (\(c.failures.count) diffs, \(c.known.count) known)\n"
        return out
    }
}
