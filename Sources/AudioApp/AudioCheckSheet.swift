import SwiftUI
import AudiobookCore

/// Compares a finished chapter's audio with its text and lists the passages the audio lacks. The check runs while
/// the sheet is open; closing it cancels the check, and nothing is saved.
struct AudioCheckSheet: View {
    private enum Content {
        case checking
        case checked([AudioTextCheck.Passage])
        case failed(String)
    }

    @Environment(LibraryModel.self) private var library
    @Environment(RenderModel.self) private var render
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    let chapter: Chapter
    /// The finished chapter file, in the output folder that `OutputFolderStore` keeps open.
    let fileURL: URL
    @State private var content = Content.checking
    /// 0...1 of the file transcribed.
    @State private var progress = 0.0

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Check Audio").font(Theme.title(20))
                Text(chapter.title).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            Group {
                switch content {
                case .checking:
                    ProgressView("Listening to the chapter…", value: progress).frame(maxWidth: 260)
                case .failed(let message):
                    ContentUnavailableView("Could not check the audio", systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                case .checked(let passages) where passages.isEmpty:
                    ContentUnavailableView("No missing passages", systemImage: "checkmark.circle",
                                           description: Text("The audio lacks no run of three or more words of this chapter."))
                case .checked(let passages):
                    list(passages)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("Compares the text with a transcript made on this Mac. One or two missing words are not listed.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                Spacer()
                Button(isChecking ? "Cancel" : "Done") { dismiss() }
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 680, height: 460)
        .background(Theme.surface)
        .task { await check() }
    }

    private var isChecking: Bool {
        if case .checking = content { return true }
        return false
    }

    private func list(_ passages: [AudioTextCheck.Passage]) -> some View {
        List(passages.indices, id: \.self) { index in
            let passage = passages[index]
            let missing = Text(passage.missing).bold().foregroundStyle(Theme.ink)
            Text("… \(passage.before) \(missing) \(passage.after) …")
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(8)
                .textSelection(.enabled)
                .padding(.vertical, 4)
        }
        .scrollContentBackground(.hidden)
    }

    private func check() async {
        let id = bookID
        let chapter = chapter
        let store = library.store
        let cached = library.cachedDocument(for: id)
        let settings = render.savedPlan(for: id)?.settings ?? render.currentSettings
        do {
            // The same arguments as `RenderQueue.speakList`, so both share the cached cleaned chapter.
            let (expected, language) = try await Task.detached(priority: .userInitiated) {
                let document = try cached ?? store.loadDocument(for: id)
                let cleaned = BookImporter(booksDirectory: store.booksDirectory).cleanedChapter(
                    document: document, range: chapter.range, bookID: id,
                    isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)
                return (AudioTextCheck.expectedText(of: cleaned, fallbackTitle: chapter.title,
                                                    shapeText: settings.shapeText),
                        VoiceCatalog.resolve(settings.voiceIdentifier)?.language ?? "en-US")
            }.value
            let transcript = try await AudioTextCheck.transcribe(fileURL, language: language) { value in
                Task { @MainActor in progress = value }
            }
            let passages = await Task.detached(priority: .userInitiated) {
                AudioTextCheck.missingPassages(expected: expected, transcript: transcript)
            }.value
            content = .checked(passages)
        } catch {
            // Cancelled only by closing the sheet, so there is nothing to show then.
            if !Task.isCancelled { content = .failed(error.localizedDescription) }
        }
    }
}
