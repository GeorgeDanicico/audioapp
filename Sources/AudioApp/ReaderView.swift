import SwiftUI
import AudiobookCore

/// The text of the chapter being played. Highlights the current sentence and word, scrolls along, and plays from a
/// clicked word.
struct ReaderView: View {
    private enum Content {
        case loading
        case loaded(chapterID: UUID, [ReaderParagraph])
        case failed(String)
    }

    /// The text is loaded again when any of these changes. A chapter's render plan is only sure to be saved once the
    /// wait for its render is over.
    private struct LoadKey: Hashable {
        var bookID: UUID?
        var chapterID: UUID?
        var isWaiting: Bool
    }

    private struct ChapterMissing: LocalizedError {
        var errorDescription: String? { "The chapter is not in the audiobook's chapter list." }
    }

    @Environment(LibraryModel.self) private var library
    @Environment(PlayerModel.self) private var player
    @State private var content = Content.loading

    var body: some View {
        Group {
            if player.isWaitingForRender {
                ContentUnavailableView("This chapter is being prepared", systemImage: "hourglass",
                                       description: Text("Its text appears here when it is ready to play."))
            } else {
                switch content {
                case .loaded(let chapterID, let paragraphs) where chapterID == player.currentChapterID:
                    if paragraphs.isEmpty {
                        ContentUnavailableView("This chapter has no text", systemImage: "text.page")
                    } else {
                        ReaderText(paragraphs: paragraphs)
                    }
                case .loading, .loaded:
                    ProgressView("Loading…")
                case .failed(let message):
                    ContentUnavailableView("Could not load the text", systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Set here and not in `ReaderText`, which is redrawn with every word: a new action redraws all paragraphs.
        .environment(\.openURL, OpenURLAction { url in
            guard let target = ReaderParagraph.target(of: url) else { return .discarded }
            player.play(fromSentence: target.sentenceIndex, offset: target.offset)
            return .handled
        })
        .task(id: LoadKey(bookID: player.currentBookID, chapterID: player.currentChapterID,
                          isWaiting: player.isWaitingForRender)) { await load() }
    }

    /// The same arguments as `RenderQueue.speakList`, so both share the cached cleaned chapter.
    private func load() async {
        content = .loading
        guard !player.isWaitingForRender, let bookID = player.currentBookID,
              let chapterID = player.currentChapterID else { return }
        let store = library.store
        let cached = library.cachedDocument(for: bookID)
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                guard let chapter = RenderQueue.savedPlan(booksDirectory: store.booksDirectory, bookID: bookID)?
                    .chapters.first(where: { $0.id == chapterID }) else { throw ChapterMissing() }
                let document = try cached ?? store.loadDocument(for: bookID)
                let cleaned = BookImporter(booksDirectory: store.booksDirectory).cleanedChapter(
                    document: document, range: chapter.range, bookID: bookID,
                    isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)
                return cleaned.paragraphs.enumerated().compactMap { ReaderParagraph(id: $0.offset, $0.element) }
            }
        }.value
        // Another chapter was chosen meanwhile.
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let paragraphs): content = .loaded(chapterID: chapterID, paragraphs)
        case .failure(let error): content = .failed(error.localizedDescription)
        }
    }
}

/// The scrolling text of one chapter.
private struct ReaderText: View {
    /// The highlight is read again when any of these changes; while playing it is read all the time.
    private struct HighlightKey: Hashable {
        var isPlaying: Bool
        /// Changes with a seek. nil while playing, so the text is not redrawn with every time update.
        var pausedAt: Double?
    }

    /// Where the current sentence is in the visible part of the text.
    private struct SentenceSpot: Equatable {
        var sentence: Int
        var isFollowing: Bool
        var top: CGFloat
        var bottom: CGFloat
    }

    private static let sentenceID = "current sentence"

    @Environment(PlayerModel.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let paragraphs: [ReaderParagraph]
    @State private var highlight: ReadAlongHighlight?
    /// False after the user scrolled away.
    @State private var isFollowing = true
    @State private var visibleHeight: CGFloat = 0
    /// The last sentence checked for being in view, so each one is scrolled to at most once.
    @State private var checkedSentence: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(paragraphs) { paragraph in
                        let current = highlight.flatMap { paragraph.contains(sentence: $0.sentenceIndex) ? $0 : nil }
                        ReaderParagraphView(paragraph: paragraph, highlight: current)
                            .equatable()
                            .background(alignment: .top) {
                                if let current { sentenceMarker(paragraph, current.sentenceIndex, proxy) }
                            }
                            .id(paragraph.id)
                    }
                }
                .padding(.horizontal, 28)
            }
            .contentMargins(.vertical, 16, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { visibleHeight = $0 }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { isFollowing = false }
            }
            .onChange(of: highlight?.sentenceIndex) { old, new in
                guard isFollowing, let paragraph = currentParagraph else { return }
                // Also when going back to the first sentence of a long paragraph.
                let isNewParagraph = old.map { !paragraph.contains(sentence: $0) } ?? true
                if isNewParagraph || new == paragraph.firstSentence { scrollToParagraph(proxy) }
            }
            .overlay(alignment: .bottom) {
                if !isFollowing, highlight != nil {
                    Button("Back to current", systemImage: "arrow.uturn.backward") {
                        isFollowing = true
                        checkedSentence = nil
                        scrollToParagraph(proxy)
                    }
                    .buttonStyle(.pillPrimary)
                    .padding(.bottom, 14)
                }
            }
        }
        .task(id: HighlightKey(isPlaying: player.isPlaying, pausedAt: player.isPlaying ? nil : player.elapsed)) {
            updateHighlight()
            while player.isPlaying {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                updateHighlight()
            }
        }
    }

    private var currentParagraph: ReaderParagraph? {
        guard let highlight else { return nil }
        return paragraphs.first { $0.contains(sentence: highlight.sentenceIndex) }
    }

    private func updateHighlight() {
        let now = player.readAlongHighlight()
        if now != highlight { highlight = now }
    }

    // MARK: - Following

    /// Shows the current paragraph from its top. Only moving on to the next one is animated: after a jump, the
    /// place of the current sentence must be known at once.
    private func scrollToParagraph(_ proxy: ScrollViewProxy) {
        guard let currentParagraph else { return }
        let movesOn = highlight?.sentenceIndex == currentParagraph.firstSentence
        withAnimation(movesOn && !reduceMotion ? .easeInOut(duration: 0.35) : nil) {
            proxy.scrollTo(currentParagraph.id, anchor: .top)
        }
    }

    /// Invisible view over the current sentence, to know whether it is in view and to scroll to it when not. Matters
    /// in a paragraph longer than the window; its first sentence is always shown by `scrollToParagraph`.
    private func sentenceMarker(_ paragraph: ReaderParagraph, _ sentence: Int, _ proxy: ScrollViewProxy) -> some View {
        let range = paragraph.range(ofSentence: sentence) ?? NSRange()
        let text = paragraph.plainText as NSString
        let firstWordEnd = text.range(of: " ", range: range).location
        let isFollowing = isFollowing
        return SentenceMarkerLayout {
            Text(text.substring(to: firstWordEnd == NSNotFound ? NSMaxRange(range) : firstWordEnd))
                .readerFont(paragraph).hidden()
            Text(text.substring(to: NSMaxRange(range)))
                .readerFont(paragraph).hidden()
            Color.clear
                .id(Self.sentenceID)
                .onGeometryChange(for: SentenceSpot.self) {
                    let frame = $0.frame(in: .scrollView)
                    return SentenceSpot(sentence: sentence, isFollowing: isFollowing, top: frame.minY, bottom: frame.maxY)
                } action: { spot in
                    guard spot.isFollowing, checkedSentence != spot.sentence else { return }
                    checkedSentence = spot.sentence
                    guard spot.sentence != paragraph.firstSentence,
                          spot.top < 0 || spot.bottom > visibleHeight else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                        proxy.scrollTo(Self.sentenceID, anchor: .top)
                    }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Places its third view over one sentence of a paragraph, from two texts: the paragraph up to the sentence's first
/// word, and up to its end.
private struct SentenceMarkerLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[1].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: proposal.width, height: nil)
        for text in subviews.prefix(2) { text.place(at: bounds.origin, proposal: width) }
        let start = subviews[0].dimensions(in: width)
        let top = start[.lastTextBaseline] - start[.firstTextBaseline]
        let bottom = subviews[1].sizeThatFits(width).height
        subviews[2].place(at: CGPoint(x: bounds.minX, y: bounds.minY + top),
                          proposal: ProposedViewSize(width: bounds.width, height: max(0, bottom - top)))
    }
}

/// One paragraph. Redrawn only when its own highlight changes.
private struct ReaderParagraphView: View, Equatable {
    let paragraph: ReaderParagraph
    /// nil when the current sentence is in another paragraph.
    let highlight: ReadAlongHighlight?

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.highlight == b.highlight && a.paragraph == b.paragraph
    }

    var body: some View {
        Text(highlightedText)
            .readerFont(paragraph)
            .foregroundStyle(Theme.ink)
            .tint(Theme.ink)  // the color of links
            .frame(maxWidth: .infinity, alignment: .leading)
            // One element with the whole text, instead of a link for each word.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(paragraph.plainText)
            .accessibilityAddTraits(paragraph.isHeading ? .isHeader : .isStaticText)
    }

    private var highlightedText: AttributedString {
        var text = paragraph.text
        guard let highlight else { return text }
        // A range that does not fit the text gives nil and is not highlighted.
        if let range = paragraph.range(ofSentence: highlight.sentenceIndex).flatMap({ Range($0, in: text) }) {
            text[range].swiftUI.backgroundColor = Theme.accentSoft
        }
        if let range = paragraph.range(ofWordIn: highlight).flatMap({ Range($0, in: text) }) {
            text[range].swiftUI.backgroundColor = Theme.accent.opacity(0.4)
            text[range].swiftUI.underlineStyle = .single
        }
        return text
    }
}

private extension Text {
    func readerFont(_ paragraph: ReaderParagraph) -> some View {
        font(paragraph.isHeading ? Theme.title(20) : .system(size: 16, design: .serif)).lineSpacing(4)
    }
}
