import Foundation

/// Splits a book into chapters: the first strategy that returns a result supplies the starts,
/// then kinds are classified and ranges built.
public struct ChapterDetector: Sendable {
    public var strategies: [any ChapterStrategy]

    /// Strategies are tried in order; the first non-nil result wins.
    public init(strategies: [any ChapterStrategy]) {
        self.strategies = strategies
    }

    /// The default detector: the PDF's bookmarks when they look like a chapter list, else the printed table
    /// of contents when the book has a usable one, else fixed chunks.
    /// Bookmarks go first: their destinations do not depend on finding heading text, which real books
    /// draw as images or lose to extraction (ligatures, glyphs without text); most reader-made PDFs have no
    /// bookmarks, and then `OutlineStrategy` returns nil and the contents strategy runs as before.
    /// (`init()` used to mean "no strategies"; nothing called it, so it now means `default`.)
    public static let `default` = ChapterDetector(strategies: [OutlineStrategy(), TOCStrategy(), FixedChunkStrategy()])

    public init() {
        self = .default
    }

    /// Detects chapters. When the bookmarks win but a `TOCStrategy` in the list gives at least
    /// `coarseOutlineFactor` times as many sections, the contents result is used instead (with a warning).
    /// If no strategy applies, returns a result with no chapters
    /// (method `.fixedChunks`) and a warning.
    public func detect(_ document: ExtractedDocument) -> DetectionResult {
        Signposts.signposter.withIntervalSignpost("Detect") { () -> DetectionResult in
            // The layout is built at most once, and only when a strategy needs it.
            var cachedLayout: Layout?
            let layout: () -> Layout = {
                if let cachedLayout { return cachedLayout }
                let built = Layout(document)
                cachedLayout = built
                return built
            }
            for strategy in strategies {
                let found: StrategyResult?
                if let outline = strategy as? OutlineStrategy {
                    found = outline.findStarts(in: document, layout: layout)
                } else if let contents = strategy as? TOCStrategy {
                    found = contents.findStarts(in: document, layout: layout)
                } else {
                    found = strategy.findStarts(in: document)
                }
                guard let found else { continue }
                let result = build(found, document)
                // Bookmarks coarser than the printed contents (only the parts, say) would lose chapters: when the
                // contents strategy gives at least twice as many sections, it wins.
                if found.method == .outline,
                   let contents = strategies.lazy.compactMap({ $0 as? TOCStrategy }).first,
                   let fromContents = contents.findStarts(in: document, layout: layout) {
                    var alternative = build(fromContents, document)
                    if alternative.chapters.count >= Self.coarseOutlineFactor * result.chapters.count {
                        alternative.warnings.insert("The bookmarks give \(result.chapters.count) sections but the table of contents gives \(alternative.chapters.count); the table of contents was used.", at: 0)
                        return alternative
                    }
                }
                return result
            }
            return DetectionResult(chapters: [], method: .fixedChunks,
                                   warnings: ["No detection strategy produced a result."])
        }
    }

    /// The contents result replaces the bookmarks' when it has at least this many times as many sections.
    static let coarseOutlineFactor = 2

    private func build(_ found: StrategyResult, _ document: ExtractedDocument) -> DetectionResult {
        let built = RangeBuilder.buildWithWarnings(starts: found.starts, document: document)
        let chapters = built.chapters
            .map { chapter -> DetectedChapter in
                var c = chapter
                c.kind = KindClassifier.kind(for: c.title)
                return c
            }
        return DetectionResult(chapters: chapters, method: found.method, tocPages: found.tocPages,
                               pageOffset: found.pageOffset, warnings: found.warnings + built.warnings)
    }
}
