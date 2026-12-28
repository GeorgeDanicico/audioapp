import SwiftUI
import AudiobookCore

/// The lines cleanup left out of one chapter, with page and reason. Read only.
struct RemovedTextSheet: View {
    private struct Row: Identifiable {
        let id: Int
        let line: RemovedLine
    }

    private enum Content {
        case loading
        case loaded([Row])
        case failed(String)
    }

    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    let chapter: Chapter
    /// Called when a line is double-clicked; the sheet closes itself first.
    let onOpen: (TextPosition) -> Void
    @State private var content = Content.loading
    @State private var selection: Int?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Removed Text").font(Theme.title(20))
                Text(chapter.title).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            Group {
                switch content {
                case .loading:
                    ProgressView("Loading…")
                case .failed(let message):
                    ContentUnavailableView("Could not load the removed text", systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                case .loaded(let rows) where rows.isEmpty:
                    ContentUnavailableView("Nothing was removed", systemImage: "checkmark.circle",
                                           description: Text("Cleanup left no lines out of this chapter."))
                case .loaded(let rows):
                    table(rows)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("Double-click a line to open it in the Pages tab.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 680, height: 460)
        .background(Theme.surface)
        .task { await load() }
    }

    private func table(_ rows: [Row]) -> some View {
        Table(rows, selection: $selection) {
            TableColumn("Page") { row in
                Text("\(row.line.position.pageIndex + 1)").monospacedDigit()
            }
            .width(45)
            TableColumn("Reason") { row in
                Text(reasonName(row.line.reason))
            }
            .width(90)
            TableColumn("Text") { row in
                Text(row.line.text).lineLimit(1).help(row.line.text)
            }
        }
        .contextMenu(forSelectionType: Int.self) { _ in
        } primaryAction: { ids in
            guard let id = ids.first else { return }
            dismiss()
            onOpen(rows[id].line.position)
        }
    }

    /// The same arguments as `RenderQueue.speakList`, so both share the cached cleaned chapter.
    private func load() async {
        let id = bookID
        let chapter = chapter
        let store = library.store
        let cached = library.cachedDocument(for: id)
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                let document = try cached ?? store.loadDocument(for: id)
                return BookImporter(booksDirectory: store.booksDirectory).cleanedChapter(
                    document: document, range: chapter.range, bookID: id,
                    isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)
            }
        }.value
        switch result {
        case .success(let cleaned):
            let lines = cleaned.removed.sorted { $0.position < $1.position }
            content = .loaded(lines.enumerated().map { Row(id: $0.offset, line: $0.element) })
        case .failure(let error): content = .failed(error.localizedDescription)
        }
    }

    private func reasonName(_ reason: RemovalReason) -> String {
        switch reason {
        case .pageNumber: "Page number"
        case .runningHeader: "Header"
        case .runningFooter: "Footer"
        case .footnote: "Footnote"
        case .code: "Code"
        case .symbols: "Symbols"
        }
    }
}
