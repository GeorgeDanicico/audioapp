import SwiftUI
import AudiobookCore

/// Storage & Settings page: shows where every kind of file is saved, with shortcuts to open them.
struct StorageSettingsPage: View {
    @Environment(OutputFolderStore.self) private var outputFolder
    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    @State private var booksUsage: DiskUsage?
    @State private var tab: SettingsTab = .general

    private enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case advancedAudio = "Advanced Audio"
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Storage & Settings").font(Theme.title(30))
                    Text(tab == .general ? "See where your books and audiobooks are saved."
                                         : "Fine-tune how new audiobooks sound.")
                        .foregroundStyle(Theme.inkSecondary)
                }
                .padding(.top, 40)

                Picker("Section", selection: $tab) {
                    ForEach(SettingsTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)

                if tab == .advancedAudio {
                    AdvancedAudioSection(render: render)
                } else {
                HStack(spacing: 14) {
                    StatTile(value: "\(library.books.count)", label: library.books.count == 1 ? "Book" : "Books",
                             icon: "books.vertical.fill")
                    StatTile(value: library.books.reduce(0) { $0 + $1.pageCount }.formatted(), label: "Pages",
                             icon: "doc.text.fill")
                    StatTile(value: booksUsage.map { $0.bytes.formatted(.byteCount(style: .file)) } ?? "…",
                             label: "Used by imported books", icon: "internaldrive.fill")
                }

                VStack(alignment: .leading, spacing: 4) {
                    sectionHeader("Where things are saved", icon: "folder.fill")
                    LocationRow(
                        icon: "headphones",
                        title: "Audiobooks",
                        detail: "Finished chapters are saved here as M4A files. This is the folder you chose.",
                        url: outputFolder.folderURL,
                        emptyText: "No folder chosen yet",
                        revealSelects: false
                    ) {
                        Button("Change…", systemImage: "folder.badge.gearshape") { outputFolder.chooseFolder() }
                            .buttonStyle(.pillPrimary)
                    }
                    divider
                    LocationRow(
                        icon: "doc.richtext",
                        title: "Imported books",
                        detail: "The app keeps its own copy of each PDF you import, with its extracted text and cover. One folder per book.",
                        url: library.store.booksDirectory,
                        revealSelects: false
                    )
                    divider
                    LocationRow(
                        icon: "list.bullet.rectangle",
                        title: "Library list",
                        detail: "The list of books in your library, with their titles and authors.",
                        url: library.store.libraryURL,
                        revealSelects: true
                    )
                }
                .card()

                VoiceCard(render: render)

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("Good to know", icon: "lightbulb.fill")
                    tip("Removing a book deletes only the app’s copy. Your original PDF is never touched.")
                    tip("Drop PDFs anywhere on the window to import them, or press ⌘O.")
                    tip("Open a book and use the Chapters tab to pick which chapters become audio.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                }

                Text("AudioApp \(appVersion)")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task(id: library.books.count) {
            let url = library.store.booksDirectory
            booksUsage = await Task.detached(priority: .utility) { DiskUsage.measure(url) }.value
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 1).padding(.vertical, 6)
    }

    private func sectionHeader(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.accent)
            .padding(.bottom, 8)
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Theme.accent).frame(width: 5, height: 5).offset(y: -2)
            Text(text).foregroundStyle(Theme.ink)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

// MARK: - Pieces

/// Voice picker, the Kokoro model download and speech rate for new audiobooks.
private struct VoiceCard: View {
    let render: RenderModel
    /// Loaded off the main thread: listing system voices is slow, and slower while a render is speaking.
    @State private var voices: [VoiceInfo]?
    @State private var kokoro = KokoroModelStatus()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Voice", systemImage: "waveform")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.accent)

            if let voices {
                HStack {
                    Text("Voice").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Picker("Voice", selection: voiceBinding) {
                        Section("Natural voices (Kokoro)") {
                            ForEach(voices.filter { $0.engine == .kokoro }) { voice in
                                Text("\(voice.name) · \(accent(voice.language))").tag(voice.identifier)
                            }
                        }
                        let apple = voices.filter { $0.engine == .apple }
                        if !apple.isEmpty {
                            Section("Apple voices") {
                                ForEach(apple) { voice in
                                    Text("\(voice.name) · \(voice.language) · \(qualityName(voice.quality))")
                                        .tag(voice.identifier)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 320)
                }
            } else {
                HStack {
                    Text("Voice").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }

            modelRow

            HStack(spacing: 12) {
                Text("Speed").font(.system(size: 14, weight: .semibold))
                Spacer()
                Image(systemName: "tortoise.fill").foregroundStyle(Theme.inkSecondary)
                Slider(value: rateBinding, in: Double(RenderModel.rateRange.lowerBound)...Double(RenderModel.rateRange.upperBound),
                       step: 0.01)
                    .frame(maxWidth: 220)
                Image(systemName: "hare.fill").foregroundStyle(Theme.inkSecondary)
                Text(String(format: "%.2f", render.speechRate)).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
                Button("Reset") { render.speechRate = 0.5 }
                    .buttonStyle(.pillSubtle)
                    .disabled(render.speechRate == 0.5)
            }

            Text("Voice and speed apply to audiobooks you create from now on. Natural voices run on this Mac with the Kokoro model; nothing is sent online after the one-time download.")
                .font(.callout).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task {
            voices = await Task.detached(priority: .userInitiated) { VoiceCatalog.allVoices() }.value
        }
        .task { await kokoro.watch() }
    }

    /// Download state of the Kokoro model, with Download or Delete.
    @ViewBuilder private var modelRow: some View {
        HStack(spacing: 10) {
            Text("Natural voices").font(.system(size: 14, weight: .semibold))
            Spacer()
            switch kokoro.state {
            case .notInstalled:
                Text("Not downloaded (about \(Self.size(KokoroDownload.Route.current.downloadBytes)))")
                    .foregroundStyle(Theme.inkSecondary)
                Button("Download", systemImage: "arrow.down.circle") { kokoro.download() }
                    .buttonStyle(.pillPrimary)
            case .preparing:
                // Downloading shows progress; loading an installed model (or the last compile step) shows a spinner.
                if let fraction = kokoro.downloadFraction {
                    ProgressView(value: fraction).frame(width: 140)
                    Text("\(Self.size(kokoro.folder.downloaded)) of \(Self.size(KokoroDownload.Route.current.downloadBytes))")
                        .monospacedDigit().foregroundStyle(Theme.inkSecondary)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Preparing…").foregroundStyle(Theme.inkSecondary)
                }
            case .installed, .ready:
                Text("Downloaded · \(Self.size(kokoro.folder.onDisk)) on disk").foregroundStyle(Theme.inkSecondary)
                Button("Delete", systemImage: "trash") { kokoro.remove() }
                    .buttonStyle(.pillSubtle)
                    .disabled(kokoro.isRemoving)
            case .failed(let message):
                Text(message).foregroundStyle(.red).lineLimit(2)
                Button("Try Again", systemImage: "arrow.clockwise") { kokoro.download() }
                    .buttonStyle(.pill)
            }
        }
    }

    /// Resolves against the loaded list only: this getter runs on every redraw and while the menu is open.
    private var voiceBinding: Binding<String> {
        Binding(get: { VoiceCatalog.resolve(render.voiceIdentifier, in: voices ?? [])?.identifier ?? "" },
                set: { render.voiceIdentifier = $0 })
    }

    private var rateBinding: Binding<Double> {
        Binding(get: { Double(render.speechRate) }, set: { render.speechRate = Float($0) })
    }

    private func accent(_ language: String) -> String {
        language == "en-GB" ? "British" : "American"
    }

    private func qualityName(_ quality: VoiceInfo.Quality) -> String {
        switch quality {
        case .standard: "Standard"
        case .enhanced: "Enhanced"
        case .premium: "Premium"
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Theme.accent)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.accentSoft))
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(Theme.title(20)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(label).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .card(padding: 14)
        .offset(y: isHovering ? -2 : 0)
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovering)
        .animation(.easeOut, value: value)
    }
}

/// One storage location: what it is, its full path, and buttons to open or copy it.
private struct LocationRow<Extra: View>: View {
    let icon: String
    let title: String
    let detail: String
    let url: URL?
    var emptyText = "Not set"
    /// For a file, select it in Finder; for a folder, open the folder itself.
    let revealSelects: Bool
    @ViewBuilder var extra: () -> Extra
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.callout).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(url.map { PathDisplay.friendly($0) } ?? emptyText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(url == nil ? Theme.inkSecondary : Theme.ink)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inset))
                    .help(url?.path ?? "")

                HStack(spacing: 8) {
                    extra()
                    if let url {
                        Button("Show in Finder", systemImage: "arrow.up.forward.app") { reveal(url) }
                            .buttonStyle(.pill)
                        Button(copied ? "Copied" : "Copy Path",
                               systemImage: copied ? "checkmark" : "doc.on.doc") { copy(url) }
                            .buttonStyle(.pillSubtle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func reveal(_ url: URL) {
        if revealSelects {
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url.deletingLastPathComponent())
            }
        } else {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            NSWorkspace.shared.open(url)
        }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { copied = false }
        }
    }
}

extension LocationRow where Extra == EmptyView {
    init(icon: String, title: String, detail: String, url: URL?, emptyText: String = "Not set",
         revealSelects: Bool) {
        self.init(icon: icon, title: title, detail: detail, url: url, emptyText: emptyText,
                  revealSelects: revealSelects, extra: { EmptyView() })
    }
}

enum PathDisplay {
    /// The path with the user's real home folder shown as `~`. Inside the sandbox `NSHomeDirectory()` is the
    /// app container, so the home folder comes from the user database instead.
    static func friendly(_ url: URL) -> String {
        let path = url.path
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return path }
        let home = String(cString: dir)
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

struct DiskUsage: Sendable {
    var bytes: Int64

    static func measure(_ folder: URL) -> DiskUsage {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        var total: Int64 = 0
        if let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) {
            for case let url as URL in items {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
                else { continue }
                total += Int64(values.totalFileAllocatedSize ?? 0)
            }
        }
        return DiskUsage(bytes: total)
    }
}
