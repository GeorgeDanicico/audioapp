import SwiftUI
import AudiobookCore

struct BookDetailView: View {
    enum DetailTab: String, CaseIterable {
        case overview = "Overview", chapters = "Chapters", pages = "Pages"

        var icon: String {
            switch self {
            case .overview: "info.circle"
            case .chapters: "list.number"
            case .pages: "doc.plaintext"
            }
        }
    }

    @Environment(LibraryModel.self) private var library
    @Environment(PlayerModel.self) private var player
    @Environment(\.openWindow) private var openWindow
    let bookID: UUID
    @State private var tab = DetailTab.overview
    @State private var document: ExtractedDocument?
    @State private var loadError: String?
    /// Set by the Chapters tab to open the Pages tab at a chapter's first line.
    @State private var pagesJump: TextPosition?

    var body: some View {
        if let book = library.book(bookID) {
            VStack(alignment: .leading, spacing: 0) {
                header(book)
                Group {
                    switch tab {
                    case .overview:
                        OverviewTab(book: book)
                    case .pages:
                        panel {
                            if let document {
                                PagesTab(document: document, jumpTo: $pagesJump)
                            } else if let loadError {
                                ContentUnavailableView("Could not load the pages", systemImage: "exclamationmark.triangle",
                                                       description: Text(loadError))
                            } else {
                                ProgressView("Loading pages…")
                            }
                        }
                    case .chapters:
                        panel {
                            ChaptersTab(bookID: bookID) { position in
                                pagesJump = position
                                tab = .pages
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.18), value: tab)
            }
            .task(id: bookID) {
                library.ensureDetection(for: bookID)
                await loadDocument()
            }
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }

    private func header(_ book: AppBook) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button("Library", systemImage: "chevron.left") { library.path = [] }
                .buttonStyle(.pill)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back to the library (⌘[)")

            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.metadata.title).font(Theme.title(26)).lineLimit(2)
                    Text(book.displayAuthor).foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 20)
                Button("Play", systemImage: "play.fill") {
                    player.resume(bookID: book.id)
                    openWindow(id: "player")
                }
                .buttonStyle(.pillPrimary)
                TabSwitcher(selection: $tab)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 36)
        .padding(.bottom, 18)
    }

    /// Wraps the dense table views in a rounded card.
    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.border.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            .padding(.horizontal, 32)
            .padding(.bottom, 28)
    }

    private func loadDocument() async {
        let id = bookID
        if let cached = library.cachedDocument(for: id) {
            document = cached
            return
        }
        let store = library.store
        let result = await Task.detached(priority: .userInitiated) {
            Result { try store.loadDocument(for: id) }
        }.value
        switch result {
        case .success(let loaded):
            library.cacheDocument(loaded, for: id)
            document = loaded
        case .failure(let error): loadError = error.localizedDescription
        }
    }
}

/// Rounded segmented control with a sliding selection pill.
private struct TabSwitcher: View {
    @Binding var selection: BookDetailView.DetailTab
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BookDetailView.DetailTab.allCases, id: \.self) { tab in
                TabButton(tab: tab, isSelected: selection == tab, namespace: pill) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = tab }
                }
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.inset))
        .overlay(Capsule().strokeBorder(Theme.border.opacity(0.6), lineWidth: 1))
    }
}

private struct TabButton: View {
    let tab: BookDetailView.DetailTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(tab.rawValue, systemImage: tab.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? Theme.accent : (isHovering ? Theme.ink : Theme.inkSecondary))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background {
                    if isSelected {
                        Capsule().fill(Theme.surface)
                            .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "pill", in: namespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
