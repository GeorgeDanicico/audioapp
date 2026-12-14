import AppKit
import SwiftUI
import AudiobookCore

struct OverviewTab: View {
    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    let book: LibraryBook
    @State private var storage: (id: UUID, usage: BookStorageUsage)?
    @State private var isLookingUp = false
    @State private var lookupChanges: [String]?
    @State private var loadedCover: (id: UUID, image: NSImage)?

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 16) {
                    CoverView(image: library.cachedCover(for: book.id)
                              ?? (loadedCover?.id == book.id ? loadedCover?.image : nil))
                        .frame(width: 220)
                    HStack(spacing: 6) {
                        Chip(text: "\(book.pageCount) pages", icon: "doc.text")
                        Chip(text: book.importedAt.formatted(date: .abbreviated, time: .omitted), icon: "calendar")
                    }
                }

                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        sectionTitle("Details", icon: "text.book.closed")
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 12) {
                            row("Title", book.metadata.title, source: book.metadata.titleSource)
                            row("Author", book.displayAuthor, source: book.metadata.authorSource)
                            row("ISBN (used)", book.metadata.isbn ?? "None")
                            row("ISBNs found", book.isbns.isEmpty ? "None" : book.isbns.joined(separator: "\n"))
                            row("Pages", "\(book.pageCount)")
                            row("Body font size", "\(book.bodyFontSize.formatted()) pt")
                            row("Extraction time", "\(book.extractionSeconds.formatted(.number.precision(.fractionLength(2)))) s (whole import)")
                            row("File", book.originalFileName)
                            row("SHA-256", book.sha256, monospaced: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()

                    VStack(alignment: .leading, spacing: 14) {
                        sectionTitle("Storage", icon: "internaldrive")
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 12) {
                            storageRows
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        sectionTitle("Actions", icon: "sparkles")
                        HStack(spacing: 10) {
                            Button("Look up online", systemImage: "globe") { lookUp() }
                                .buttonStyle(.pillPrimary)
                                .disabled(isLookingUp)
                            Button("Show stored PDF in Finder", systemImage: "folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([library.store.pdfURL(for: book.id)])
                            }
                            .buttonStyle(.pill)
                            if isLookingUp { ProgressView().controlSize(.small) }
                        }
                        Text("Looking up sends the book’s ISBN or title to Open Library. Good values from the PDF are never overwritten.")
                            .font(.caption).foregroundStyle(Theme.inkSecondary)

                        if let lookupChanges {
                            VStack(alignment: .leading, spacing: 4) {
                                if lookupChanges.isEmpty {
                                    Text("Nothing changed: no match, no network, or the existing values are already good.")
                                } else {
                                    ForEach(lookupChanges, id: \.self) { Text($0) }
                                }
                            }
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.inset))
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                    .animation(.easeOut(duration: 0.2), value: lookupChanges)
                }
                .frame(maxWidth: 640, alignment: .leading)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task(id: book.id) {
            guard library.cachedCover(for: book.id) == nil,
                  let image = await library.loadCover(for: book.id) else { return }
            loadedCover = (book.id, image)
        }
        .task(id: StorageKey(bookID: book.id, chapterFiles: chapterFiles)) {
            await render.loadStatusesIfNeeded(for: book.id)
            let key = StorageKey(bookID: book.id, chapterFiles: chapterFiles)
            let books = library.store.booksDirectory
            let usage = await Task.detached(priority: .utility) {
                BookStorageUsage.measure(booksDirectory: books, bookID: key.bookID, chapterFiles: key.chapterFiles)
            }.value
            storage = (key.bookID, usage)
        }
    }

    /// Finished chapter files of this book, sorted so the measuring task restarts only when they change.
    private var chapterFiles: [URL] {
        (render.statuses[book.id] ?? [:]).values.compactMap { status in
            if case .ready(let url, _) = status { url } else { nil }
        }
        .sorted { $0.path < $1.path }
    }

    @ViewBuilder private var storageRows: some View {
        if let usage = storage?.id == book.id ? storage?.usage : nil {
            let audio = usage.audio.files == 0 ? "None yet"
                : "\(size(usage.audio.bytes)) · \(usage.audio.files) \(usage.audio.files == 1 ? "chapter" : "chapters")"
            row("Audiobook", audio, note: "Finished chapter files in the output folder")
            row("App data", size(usage.appData.bytes),
                note: usage.renderCache.bytes > 0
                    ? "Includes \(size(usage.renderCache.bytes)) of audio for chapters still rendering"
                    : "Stored PDF, text and render progress")
        } else {
            row("Audiobook", "…")
            row("App data", "…")
        }
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.accent)
    }

    private func row(_ label: String, _ value: String, source: MetadataSource? = nil,
                     note: String? = nil, monospaced: Bool = false) -> some View {
        GridRow {
            Text(label).foregroundStyle(Theme.inkSecondary).gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(monospaced ? .system(.caption, design: .monospaced) : .body)
                    .textSelection(.enabled)
                if let source {
                    Text("from \(source.label)").font(.caption).foregroundStyle(Theme.inkSecondary)
                }
                if let note {
                    Text(note).font(.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
        }
    }

    private func lookUp() {
        isLookingUp = true
        lookupChanges = nil
        let before = book.metadata
        let isbns = book.isbns
        let id = book.id
        Task {
            let after = await BookLookup(client: OpenLibraryClient()).improve(before, isbns: isbns)
            var changes: [String] = []
            if after.title != before.title || after.titleSource != before.titleSource {
                changes.append("Title: “\(before.title)” → “\(after.title)” (\(after.titleSource.label))")
            }
            if after.author != before.author || after.authorSource != before.authorSource {
                changes.append("Author: \(before.author ?? "unknown") → \(after.author ?? "unknown") (\(after.authorSource.label))")
            }
            if after.isbn != before.isbn {
                changes.append("ISBN: \(before.isbn ?? "none") → \(after.isbn ?? "none")")
            }
            if !changes.isEmpty { library.updateMetadata(after, for: id) }
            lookupChanges = changes
            isLookingUp = false
        }
    }
}

/// What the storage sizes depend on: the book and its finished chapter files.
private struct StorageKey: Hashable, Sendable {
    var bookID: UUID
    var chapterFiles: [URL]
}

extension MetadataSource {
    var label: String {
        switch self {
        case .pdfInfo: "PDF Info fields"
        case .titlePage: "title page text"
        case .fileName: "file name"
        case .onlineLookup: "online lookup"
        case .none: "nothing (no source)"
        }
    }
}
