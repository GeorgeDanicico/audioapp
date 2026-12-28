import SwiftUI
import AppKit
import AudiobookCore

/// Detected chapters of one book: how they were found, warnings, and a table to check them.
struct ChaptersTab: View {
    private struct Row: Identifiable {
        let index: Int
        let chapter: DetectedChapter
        let chapterID: UUID
        var id: Int { index }
    }

    /// A finished chapter whose audio is compared with its text in a sheet.
    private struct AudioCheck: Identifiable {
        let chapter: Chapter
        let fileURL: URL
        var id: UUID { chapter.id }
    }

    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    @Environment(OutputFolderStore.self) private var outputFolder
    @Environment(PlayerModel.self) private var player
    @Environment(\.openWindow) private var openWindow
    let bookID: UUID
    /// Called with a line to show in the Pages tab: the chapter's first line when a row is opened (double-click
    /// or context menu), or a line double-clicked in the removed text sheet.
    var onShowStart: (TextPosition) -> Void = { _ in }
    @State private var selection: Int?
    /// The chapter whose removed lines are shown in a sheet.
    @State private var removedTextChapter: Chapter?
    /// A removed line to open once that sheet has closed, as opening it leaves this tab.
    @State private var removedLineToShow: TextPosition?
    @State private var audioCheck: AudioCheck?

    var body: some View {
        switch library.detections[bookID] {
        case nil, .running:
            ProgressView("Detecting chapters…")
        case .failed(let message):
            ContentUnavailableView("Chapter detection failed", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .done(let result) where result.chapters.isEmpty:
            VStack(spacing: 0) {
                header(result)
                ContentUnavailableView("No chapters found", systemImage: "list.number",
                                       description: Text("No detection strategy produced chapters for this book."))
            }
        case .done(let result):
            content(result)
        }
    }

    // MARK: - Content

    private func content(_ result: DetectionResult) -> some View {
        let ids = library.chapterIDs(for: bookID, result: result)
        let rows = result.chapters.enumerated().map { Row(index: $0.offset, chapter: $0.element, chapterID: ids[$0.offset]) }
        let included = rows.filter { isIncluded($0) }
        let totalSeconds = included.reduce(0) { $0 + $1.chapter.estimatedSeconds }
        return VStack(spacing: 0) {
            header(result)
            renderBar(result, includedCount: included.count)
            Divider()
            Table(rows, selection: $selection) {
                TableColumn("Include") { row in
                    Toggle("Include", isOn: includeBinding(row)).labelsHidden()
                }
                .width(55)
                TableColumn("Title") { row in
                    Text(row.chapter.title).lineLimit(1)
                        .help(row.chapter.tocLabel.map { "\(row.chapter.title)\nContents label: \($0)" } ?? row.chapter.title)
                        .dimmed(!isIncluded(row))
                }
                TableColumn("Kind") { row in
                    Text(kindName(row.chapter.kind)).dimmed(!isIncluded(row))
                }
                .width(50)
                TableColumn("Pages") { row in
                    Text("\(row.chapter.start.pageIndex + 1)–\(row.chapter.endPage + 1)")
                        .monospacedDigit().dimmed(!isIncluded(row))
                }
                .width(75)
                TableColumn("Starts with") { row in
                    Text(row.chapter.preview).lineLimit(1).help(row.chapter.preview)
                        .dimmed(!isIncluded(row))
                }
                TableColumn("Match") { row in
                    matchLabel(row.chapter.match).dimmed(!isIncluded(row))
                }
                .width(80)
                TableColumn("Length") { row in
                    Text(format(row.chapter.estimatedSeconds)).monospacedDigit().dimmed(!isIncluded(row))
                }
                .width(70)
                TableColumn("Audio") { row in
                    AudioStatusCell(status: render.status(of: row.chapterID, in: bookID))
                }
                .width(110)
            }
            .contextMenu(forSelectionType: Int.self) { ids in
                if let index = ids.first, result.chapters.indices.contains(index) {
                    let chapterID = rows[index].chapterID
                    let status = render.status(of: chapterID, in: bookID)
                    Button("Render Next", systemImage: "forward.end") {
                        renderNext(index, result)
                    }
                    .disabled(!canRender || status?.isFinished == true || status?.isRendering == true)
                    Button("Play from Here", systemImage: "play.fill") {
                        player.play(bookID: bookID, chapterID: chapterID)
                        openWindow(id: WindowID.player)
                    }
                    .disabled(!canRender || !library.isIncluded(result.chapters[index], at: index, in: bookID))
                    Button("Show Removed Text…", systemImage: "text.badge.minus") {
                        removedTextChapter = Chapter(order: index, detected: result.chapters[index], id: chapterID)
                    }
                    if case .ready(let url, _) = status {
                        Button("Check Audio…", systemImage: "waveform.badge.magnifyingglass") {
                            audioCheck = AudioCheck(
                                chapter: Chapter(order: index, detected: result.chapters[index], id: chapterID),
                                fileURL: url)
                        }
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first { onShowStart(result.chapters[id].start) }
            }
            .sheet(item: $removedTextChapter) {
                if let position = removedLineToShow {
                    removedLineToShow = nil
                    onShowStart(position)
                }
            } content: { chapter in
                RemovedTextSheet(bookID: bookID, chapter: chapter) { removedLineToShow = $0 }
            }
            .sheet(item: $audioCheck) { check in
                AudioCheckSheet(bookID: bookID, chapter: check.chapter, fileURL: check.fileURL)
            }
            Divider()
            HStack {
                Text("Double-click a row to open its first page in the Pages tab.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(included.count) of \(rows.count) included · total \(format(totalSeconds))")
                    .monospacedDigit()
            }
            .padding(8)
        }
    }

    // MARK: - Rendering

    private var canRender: Bool { outputFolder.folderURL != nil }

    private func renderBar(_ result: DetectionResult, includedCount: Int) -> some View {
        HStack(spacing: 14) {
            if let progress = render.progress(for: bookID) {
                Button("Stop", systemImage: "stop.fill") {
                    Task { await render.stop(bookID: bookID) }
                }
                .buttonStyle(.pill)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Rendering \(progress.current) of \(progress.total)")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    ProgressView(value: progress.fraction).frame(maxWidth: 260)
                }
            } else {
                Button("Create Audiobook", systemImage: "waveform") { create(result) }
                    .buttonStyle(.pillPrimary)
                    .disabled(!canRender || includedCount == 0)
                if !canRender {
                    Text("Choose an output folder in Storage & Settings first.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                } else if includedCount == 0 {
                    Text("Include at least one chapter.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func create(_ result: DetectionResult) {
        guard let book = library.book(bookID) else { return }
        let id = bookID
        Task {
            await render.createAudiobook(book: book, result: result) { library.isIncluded(result.chapters[$0], at: $0, in: id) }
        }
    }

    private func renderNext(_ index: Int, _ result: DetectionResult) {
        guard let book = library.book(bookID) else { return }
        let id = bookID
        Task {
            await render.renderNext(book: book, result: result, index: index) {
                library.isIncluded(result.chapters[$0], at: $0, in: id)
            }
        }
    }

    private func header(_ result: DetectionResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Label(methodName(result.method), systemImage: "list.number").font(.headline)
                Text("\(result.chapters.count) chapters")
                if !result.tocPages.isEmpty {
                    Text("Contents on \(pageList(result.tocPages))")
                }
                if let offset = result.pageOffset {
                    Text("Page offset \(offset >= 0 ? "+" : "")\(offset)")
                        .help("PDF page index minus printed page number")
                }
                Spacer()
            }
            if !result.warnings.isEmpty {
                DisclosureGroup("\(result.warnings.count) warning\(result.warnings.count == 1 ? "" : "s")") {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(result.warnings.indices, id: \.self) { index in
                            let warning = result.warnings[index]
                            Text(warning).font(.callout).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .foregroundStyle(.orange)
            }
        }
        .padding(10)
    }

    // MARK: - Helpers

    private func isIncluded(_ row: Row) -> Bool {
        library.isIncluded(row.chapter, at: row.index, in: bookID)
    }

    private func includeBinding(_ row: Row) -> Binding<Bool> {
        Binding(get: { isIncluded(row) },
                set: { library.setIncluded($0, chapter: row.chapter, at: row.index, in: bookID) })
    }

    private func pageList(_ pages: [Int]) -> String {
        guard let first = pages.min(), let last = pages.max() else { return "" }
        return first == last ? "page \(first + 1)" : "pages \(first + 1)–\(last + 1)"
    }

    private func methodName(_ method: DetectionMethod) -> String {
        switch method {
        case .outline: "Bookmarks"
        case .tableOfContents: "Table of contents"
        case .fixedChunks: "Fixed chunks"
        }
    }

    private func kindName(_ kind: ChapterKind) -> String {
        switch kind {
        case .front: "Front"
        case .body: "Body"
        case .back: "Back"
        }
    }

    @ViewBuilder private func matchLabel(_ match: MatchQuality) -> some View {
        switch match {
        case .exact: Text("Exact")
        case .fuzzy: Text("Fuzzy")
        case .estimated:
            Label("Estimated", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help("The heading was not found; the start is a guess.")
        }
    }

    private func format(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }
}

private extension View {
    func dimmed(_ isDimmed: Bool) -> some View { opacity(isDimmed ? 0.45 : 1) }
}

/// The Audio column: queued, rendering with progress, ready with duration, or failed.
private struct AudioStatusCell: View {
    let status: ChapterRenderStatus?

    var body: some View {
        switch status {
        case nil:
            Text("–").foregroundStyle(Theme.inkSecondary)
        case .queued:
            Label("Queued", systemImage: "clock").foregroundStyle(Theme.inkSecondary)
        case .rendering(let progress):
            HStack(spacing: 6) {
                ProgressView(value: progress).frame(width: 50)
                Text("\(Int(progress * 100))%").monospacedDigit().font(.caption)
            }
        case .ready(_, let duration):
            Label(Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)),
                  systemImage: "checkmark.circle.fill")
                .monospacedDigit().foregroundStyle(.green)
        case .failed(let message):
            Label("Failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).help(message)
        }
    }
}
