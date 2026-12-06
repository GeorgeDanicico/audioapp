import SwiftUI

/// The main window: a beige sidebar for navigation and the selected page beside it.
struct RootView: View {
    @Environment(OutputFolderStore.self) private var outputFolder
    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    @Environment(PlayerModel.self) private var player
    @State private var showOnboarding = false
    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 220)
            Rectangle().fill(Theme.border.opacity(0.6)).frame(width: 1)
            ZStack {
                switch library.section {
                case .library:
                    LibraryView().transition(.opacity.combined(with: .offset(y: 8)))
                case .settings:
                    StorageSettingsPage().transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .animation(.easeInOut(duration: 0.22), value: library.section)
        }
        .background(Theme.sidebar)
        .ignoresSafeArea()
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .preferredColorScheme(.light)
        .dropDestination(for: URL.self) { urls, _ in
            library.importFiles(urls)
        } isTargeted: {
            isDropTargeted = $0
        }
        .overlay { if isDropTargeted { DropOverlay() } }
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
        .onAppear { showOnboarding = outputFolder.needsOnboarding }
        .onChange(of: outputFolder.folderURL) { _, url in render.setOutputFolder(url) }
        .task {
            render.setOutputFolder(outputFolder.folderURL)
            library.onBookRemoved = { [render, player] id in
                await player.bookRemoved(id)
                await render.bookRemoved(id)
            }
            player.attach(render: render, library: library)
            await render.start(bookIDs: library.books.map(\.id))
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingSheet(isPresented: $showOnboarding)
                .interactiveDismissDisabled()
        }
        .alert(library.alerts.first?.title ?? "",
               isPresented: Binding(get: { !library.alerts.isEmpty && !showOnboarding },
                                    set: { if !$0 { library.dismissCurrentAlert() } }),
               presenting: library.alerts.first) { alert in
            if let id = alert.existingBookID, library.book(id) != nil {
                Button("Show Book") { library.show(id) }
                Button("OK", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { alert in
            Text(alert.message)
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    @Namespace private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(nsImage: LogoArt.appIconImage(size: 44))
                    .frame(width: 44, height: 44)
                    .padding(-4)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Audiobooks").font(Theme.title(18))
                    Text("PDF to audio").font(.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 48)
            .padding(.bottom, 22)

            Text("BROWSE")
                .font(.system(size: 10, weight: .bold)).tracking(1)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 10).padding(.bottom, 2)

            item(.library, title: "Library", icon: "books.vertical",
                 badge: library.books.isEmpty ? nil : "\(library.books.count)")
            item(.settings, title: "Storage & Settings", icon: "gearshape")

            Spacer()

            if let name = library.importingFileName {
                ImportProgressCard(fileName: name, waiting: library.waitingCount)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let id = render.activeBookID, let progress = render.progress(for: id) {
                RenderProgressCard(title: library.book(id)?.metadata.title ?? "Audiobook", progress: progress)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Button("Import PDF", systemImage: "plus") { library.showImportPanel() }
                .buttonStyle(PillButtonStyle(kind: .primary, fullWidth: true))
                .help("Import PDF books (⌘O). You can also drop PDFs on the window.")
        }
        .padding(14)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: library.importingFileName)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: render.activeBookID)
    }

    private func item(_ section: AppSection, title: String, icon: String, badge: String? = nil) -> some View {
        SidebarItem(title: title, icon: icon, badge: badge, isSelected: library.section == section,
                    namespace: selection) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                if library.section == section { library.path = [] }
                library.section = section
            }
        }
    }
}

private struct SidebarItem: View {
    let title: String
    let icon: String
    let badge: String?
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                Text(title).font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(isSelected ? Theme.accent.opacity(0.2) : Theme.border.opacity(0.6)))
                }
            }
            .foregroundStyle(isSelected ? Theme.accent : Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule().fill(Theme.surface)
                        .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "selection", in: namespace)
                } else if isHovering {
                    Capsule().fill(Theme.surface.opacity(0.5))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}

private struct ImportProgressCard: View {
    let fileName: String
    let waiting: Int

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text("Importing…").font(.system(size: 12, weight: .semibold))
                Text(fileName).font(.caption).foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
                if waiting > 0 {
                    Text("\(waiting) waiting").font(.caption2).foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .card(padding: 12)
        .padding(.bottom, 6)
    }
}

private struct RenderProgressCard: View {
    let title: String
    let progress: RenderProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Creating audiobook…").font(.system(size: 12, weight: .semibold))
            Text(title).font(.caption).foregroundStyle(Theme.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
            ProgressView(value: progress.fraction)
            Text("Chapter \(progress.current) of \(progress.total)")
                .font(.caption2).monospacedDigit().foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
        .padding(.bottom, 6)
    }
}

private struct DropOverlay: View {
    var body: some View {
        ZStack {
            Theme.background.opacity(0.75)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.bounce, options: .repeating)
                Text("Drop PDFs to import").font(Theme.title(22))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .padding(10)
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

// MARK: - Onboarding

struct OnboardingSheet: View {
    @Environment(OutputFolderStore.self) private var outputFolder
    @Binding var isPresented: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 76, height: 76)
                .background(Circle().fill(Theme.accentSoft))
            Text("Choose an output folder").font(Theme.title(22))
            Text("Audiobook chapters are saved as M4A files in a folder you pick, for example ~/Audiobooks. You can change it any time in Storage & Settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.inkSecondary)
            Button("Choose Folder…", systemImage: "folder") {
                if outputFolder.chooseFolder() { isPresented = false }
            }
            .buttonStyle(.pillPrimary)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(width: 440)
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.light)
    }
}
