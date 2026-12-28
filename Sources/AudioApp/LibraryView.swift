import SwiftUI
import AudiobookCore

/// The Library page: a grid of books, or one book's detail page when one is open.
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerModel.self) private var player
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var bookToRemove: LibraryBook?

    var body: some View {
        ZStack {
            if let id = library.path.last {
                BookDetailView(bookID: id)
                    .id(id)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
            } else {
                grid
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: library.path)
        .confirmationDialog("Remove “\(bookToRemove?.metadata.title ?? "")” from the library?",
                            isPresented: Binding(get: { bookToRemove != nil },
                                                 set: { if !$0 { bookToRemove = nil } }),
                            presenting: bookToRemove) { book in
            Button("Delete Book and Audio", role: .destructive) { library.remove(book.id, trashingAudio: true) }
            Button("Delete Book, Keep Audio") { library.remove(book.id, trashingAudio: false) }
        } message: { _ in
            Text("""
                “Delete Book and Audio” deletes all of this book’s data: the app’s copy of the PDF, chapters, \
                listening position and audiobook files. The folder with the audiobook files goes to the Trash; \
                the rest is deleted immediately.

                Your original PDF is not touched.
                """)
        }
    }

    private var filteredBooks: [LibraryBook] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let books = library.books.sorted { $0.importedAt > $1.importedAt }
        guard !q.isEmpty else { return books }
        return books.filter {
            $0.metadata.title.localizedStandardContains(q) || $0.displayAuthor.localizedStandardContains(q)
        }
    }

    // MARK: - Grid

    private var grid: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Library").font(Theme.title(30))
                    Text(subtitle).foregroundStyle(Theme.inkSecondary)
                }
                Spacer()
                if !library.books.isEmpty {
                    SearchField(prompt: "Search title or author", text: $query)
                        .frame(width: 260)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 20)

            if library.books.isEmpty {
                EmptyLibrary()
            } else if filteredBooks.isEmpty {
                ContentUnavailableView.search(text: query)
                    .foregroundStyle(Theme.inkSecondary)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 210), spacing: 22, alignment: .top)],
                              spacing: 26) {
                        ForEach(filteredBooks) { book in
                            BookCard(book: book) { library.show(book.id) }
                                .contextMenu {
                                    Button("Open") { library.show(book.id) }
                                    Button("Play", systemImage: "play.fill") {
                                        player.resume(bookID: book.id)
                                        openWindow(id: WindowID.player)
                                    }
                                    Button("Show PDF in Finder") {
                                        NSWorkspace.shared.activateFileViewerSelecting([library.store.pdfURL(for: book.id)])
                                    }
                                    Divider()
                                    Button("Remove from Library…", role: .destructive) { bookToRemove = book }
                                }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
                    .padding(.top, 4)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private var subtitle: String {
        switch library.books.count {
        case 0: "Your bookshelf is empty"
        case 1: "1 book"
        case let n: "\(n) books"
        }
    }
}

// MARK: - Book card

private struct BookCard: View {
    @Environment(LibraryModel.self) private var library
    let book: LibraryBook
    let open: () -> Void
    @State private var isHovering = false
    @State private var loadedCover: (id: UUID, image: NSImage)?

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                CoverView(image: library.cachedCover(for: book.id)
                          ?? (loadedCover?.id == book.id ? loadedCover?.image : nil))
                    .frame(height: 230)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.metadata.title)
                        .font(.system(size: 14, weight: .semibold, design: .serif))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(book.displayAuthor)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Chip(text: "\(book.pageCount) pages", icon: "doc.text")
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.accent)
                        .opacity(isHovering ? 1 : 0)
                        .offset(x: isHovering ? 0 : -6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.cardShape.fill(Theme.surface))
            .overlay(Theme.cardShape
                .strokeBorder(isHovering ? Theme.accent.opacity(0.5) : Theme.border.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(isHovering ? 0.12 : 0.05), radius: isHovering ? 16 : 8, y: isHovering ? 8 : 3)
            .scaleEffect(isHovering ? 1.025 : 1)
            .offset(y: isHovering ? -3 : 0)
            .contentShape(Theme.cardShape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isHovering)
        .task(id: book.id) {
            guard library.cachedCover(for: book.id) == nil,
                  let image = await library.loadCover(for: book.id) else { return }
            loadedCover = (book.id, image)
        }
    }
}

struct Chip: View {
    let text: String
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(Theme.inset))
    }
}

// MARK: - Empty state

private struct EmptyLibrary: View {
    @Environment(LibraryModel.self) private var library
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accent)
                .frame(width: 96, height: 96)
                .background(Circle().fill(Theme.accentSoft))
                .scaleEffect(isHovering ? 1.06 : 1)
            VStack(spacing: 6) {
                Text("No books yet").font(Theme.title(22))
                Text("Drop a PDF anywhere on this window, or import one to get started.")
                    .foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            Button("Import PDF…", systemImage: "plus") { library.showImportPanel() }
                .buttonStyle(.pillPrimary)
        }
        .padding(44)
        .frame(maxWidth: 460)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Theme.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .strokeBorder(isHovering ? Theme.accent : Theme.border,
                          style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovering)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 40)
    }
}

// MARK: - Cover

struct CoverView: View {
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Theme.inset, Theme.border.opacity(0.7)],
                                     startPoint: .top, endPoint: .bottom))
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay {
                    Image(systemName: "book.closed.fill").font(.system(size: 32))
                        .foregroundStyle(Theme.accent.opacity(0.6))
                }
        }
    }
}
