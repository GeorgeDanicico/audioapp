# Milestone 1.2 plan: chapter detection from the table of contents

Dec 6, 2026 · Supersedes the Milestone 1.2 checklist in `DESIGN.md`; that section is now rewritten (task 14).

## Approach in one paragraph

Most PDFs we target are reader-made and have no bookmarks, but nearly all keep the printed table of contents.
Detection reads the contents page (titles + printed page numbers), finds each title in the body text as an exact
line, and builds each chapter from its heading line up to the next chapter's heading line. The printed page number
is only a hint for where to search (PDF page = printed page + offset, the offset learned from the first matches).
Books without a usable contents page fall back to fixed chunks, fixed by the user in the review screen.
Detection methods are a list tried in order, so bookmarks or font-based headings can be added later without
touching the rest.

```
ExtractedDocument ─► ChapterDetector [TOCStrategy, FixedChunkStrategy] ─► DetectionResult
                                                                              │ review screen (Phase 2)
                                                                              ▼
                              TextCleaner (1.3) ◄── ChapterRange + ExtractedDocument
```

Rules that hold everywhere:
- A position is `(pageIndex, lineIndex)` from `LineRecord`; a chapter is `[start, nextStart)`.
- Every line of the book belongs to exactly one section (front matter before the first chapter is its own,
  excluded section). Nothing is ever dropped; tiny sections are merged, not deleted.
- When unsure, include. Only titles that are clearly front/back matter start excluded.

## How models are assigned

| Model | Used for |
|---|---|
| **Haiku** | Mechanical, fully specified work with little judgment: small pure functions, word lists, test helpers, docs |
| **Sonnet** | Standard implementation from a clear spec, with tests: parsing, assembly, persistence changes |
| **Opus** | Open-ended algorithms and tuning where heuristics and trade-offs decide quality |

## Tasks

| # | Task | Kind | Model | Depends on |
|---|---|---|---|---|
| 1 | Core types and detector pipeline | API / scaffolding | Sonnet | – |
| 2 | `FixedChunkStrategy` (safety net) | Small algorithm | Haiku | 1 |
| 3 | Test helper: build an `ExtractedDocument` from plain lines | Test infrastructure | Haiku | – |
| 4 | Fixture PDF with contents page, offset, running headers, mid-page chapters | Test fixtures | Sonnet | – |
| 5 | `TOCLocator`: find the contents pages | Heuristic | Sonnet | 1, 3 |
| 6 | `TOCParser`: contents lines → entries | Parsing | Sonnet | 1, 3 |
| 7 | `TitleNormalizer`: shared text normalization | Pure function | Haiku | – |
| 8 | `TitleMatcher`: find each title as a line, scoring, page offset | Core algorithm | **Opus** | 1, 3, 7 |
| 9 | `KindClassifier`: front / body / back by title | Word lists | Haiku | 1 |
| 10 | `RangeBuilder`: ranges, front-matter section, merging, length estimates | Algorithm | Sonnet | 1 |
| 11 | `TOCStrategy` assembly and end-to-end tests | Integration | Sonnet | 2, 5, 6, 8, 9, 10, 4 |
| 12 | Handoff to cleanup: `ChapterRange`, `Chapter` model, `document.json` | Persistence | Sonnet | 1 |
| 13 | Real-book harness, then tuning on real PDFs | Evaluation / tuning | Sonnet → **Opus** | 11 |
| 14 | Rewrite Milestone 1.2 in `DESIGN.md` | Docs | Haiku | 11 |

Parallel after task 1: tasks 2, 3, 4, 5, 6, 7, 9, 10 and 12 touch separate files and can run at the same time.
Task 8 waits for 3 and 7. Task 11 joins everything. Task 13 needs a real PDF.

### 1. Core types and detector pipeline — Sonnet
Files: `Sources/AudiobookCore/ChapterDetection/DetectionModels.swift`, `ChapterDetector.swift`.
- `TextPosition { pageIndex, lineIndex }`, `Comparable`.
- `DetectedChapter { title, tocLabel?, kind, start, end, headingLines, match, preview, wordCount, estimatedSeconds }`.
- `MatchQuality { exact, fuzzy, estimated }`, `DetectionMethod { tableOfContents, fixedChunks }`.
- `DetectionResult { chapters, method, tocPages, pageOffset?, warnings }`.
- `protocol ChapterStrategy { func findStarts(in: ExtractedDocument) -> StrategyResult? }`; `StrategyResult` holds
  ordered starts (title, tocLabel, position, headingLines, match) plus tocPages/offset/warnings.
- `ChapterDetector(strategies:)`: first non-nil result wins, then `KindClassifier` and `RangeBuilder` (stub them
  until 9/10 land).
Done when: it compiles, the detector with a stub strategy returns a result, tests pass.

### 2. FixedChunkStrategy — Haiku
Start a section every N pages (default 20) at line 0, titled "Part 1", "Part 2", …; `match = .estimated`.
Always returns a result. Done when: tests for 1, 20, 21 and 300 pages pass.

### 3. Test helper — Haiku
`Tests/AudiobookCoreTests/DocumentBuilder.swift`: build pages from strings, with optional font size, bold and y
position per line, and computed `bodyFontSize`. Every detection unit test uses it, so no PDF is needed.

### 4. Fixture PDF — Sonnet
Extend the spike generator (`Spikes/PDFSpike/Sources/MakeFixtures`) to write `toc-offset.pdf` into
`Tests/AudiobookCoreTests/Fixtures/` plus `toc-offset.expected.json`:
cover, title, copyright, a two-page contents with dot leaders and one wrapped title, printed page numbers offset
by 6 from PDF pages, a running header that repeats the chapter title, two chapters that start mid-page, a
"CHAPTER 3" + title heading split over two lines, Notes and Index at the end. No bookmarks.

### 5. TOCLocator — Sonnet
Scan the first max(20 pages, 10%). Score a page by a "Contents" / "Table of Contents" heading and by the share of
lines ending in a page number (≥ 40%). Extend over following pages that score alike. Returns `tocPages` or nil.
Tests: heading present, no heading but numbered list, two-page contents, no contents, a numbered list in the body
far from the start (must be ignored).

### 6. TOCParser — Sonnet
Lines → `[TOCEntry(title, printedPage: Int?, level)]`. Patterns: title + leaders + number, number first, Roman
numerals, no number. Join a numberless line with the next numbered one (wrapped title). Level from left indent.
Skip the "Contents" heading itself. Tests for every pattern.

### 7. TitleNormalizer — Haiku
Lowercase, fold accents, `&` → "and", drop punctuation, drop leading "chapter/part/book" + number (Arabic,
Roman, words), collapse spaces. Pure function with table-driven tests.

### 8. TitleMatcher — Opus
For each entry in order, with a cursor that only moves forward:
- Expected page = printed page + offset when both are known; search there, then ±1, ±2, then forward from the
  cursor. Before the offset is known, search forward from the end of the contents.
- Candidates: single lines and pairs of adjacent lines.
- Score: text match (exact > title plus prefix like "Chapter 2:" > contained in a longer sentence), plus heading
  signs (font > body, bold, all caps, short, gap above), minus running-header signs (top/bottom zone, same text on
  many pages). Minimum score to accept.
- Offset: the most common `pdfPage − printedPage` over confident matches, learned from the first 2–3.
- Not found: top of expected page as `.estimated`; without a page, skip with a warning.
Tests with task 3's builder: offset 14, mid-page start, title mentioned in a sentence before the heading, running
header equal to the title, split heading, wrong edition numbers (titles still match), missing entry.

### 9. KindClassifier — Haiku
Front: cover, title page, copyright, dedication, contents, epigraph, foreword?, preface? (foreword and preface
stay body by default: they are read aloud in most audiobooks). Back: notes, endnotes, index, bibliography,
references, acknowledgements, about the author, also by, appendix (body by default). Front/back start excluded.

### 10. RangeBuilder — Sonnet
Starts → `[DetectedChapter]`: end = next start, last ends at the end of the book; lines before the first start
become a "Front matter" section; sections under ~100 characters merge into the next; preview (first ~80
characters after the heading), word count, estimated seconds at 155 words per minute. Invariant test: every line
is in exactly one section.

### 11. TOCStrategy and end-to-end — Sonnet
Wire 5 → 6 → 8 into `TOCStrategy`; return nil (so fixed chunks run) when no contents page is found or fewer than
half the entries match. `ChapterDetector.default` = `[TOCStrategy(), FixedChunkStrategy()]`.
Done when: `toc-offset.pdf` gives exactly its expected list, and the old fixtures give sensible results.

### 12. Handoff to cleanup — Sonnet
- `ChapterRange { chapterID, start, end, headingLines }`.
- `Chapter` in `Library/Models.swift` gains `start`, `end`, `headingLines`; `startPage`/`endPage` become computed.
  Old JSON without the new fields still decodes.
- Save `ExtractedDocument` as `Books/<id>/document.json` at import, and load it back, so cleanup never re-extracts.
- Signature for 1.3 only: `TextCleaner.clean(document:range:) -> CleanedChapter` (stub).

### 13. Real books — Sonnet, then Opus
Sonnet: extend `RealBookReport` to print the detection result (contents pages, offset, each chapter with page,
match quality, preview, length) and compare with `<book>.expected.json` next to the PDF when present.
Opus: run on the real PDFs, decide which failures are worth fixing, tune scoring and thresholds, add a unit test
for each fixed case.

Outcome (Dec 6): both real books now match their expected lists. `ChapterDetector.default` is
`[OutlineStrategy, TOCStrategy, FixedChunkStrategy]`: bookmarks go first when they pass structural checks (enough
entries, page order, not page labels, not too coarse), because their destinations do not depend on heading text,
which one book draws as images and the other loses to a ligature; without bookmarks nothing changes. Bookmarks
coarser than the contents lose to it: when the contents strategy gives at least twice as many sections, its result
is used; bookmarks landing on the contents pages and generic titles ("Bookmark 3", "Page 12") are unusable. Ingest keeps
the outline (`ExtractedDocument.outline`, optional, old `document.json` still decodes). The contents strategy also
learned contents without page numbers (a "Contents" heading plus title-only lines, or a headingless chapter-number
run), wrapped titles in such lists, centered part lines, and a search bound for entries without pages.

### 14. DESIGN.md — Haiku
Replace the Milestone 1.2 checklist with this approach and link this file.

## Milestone done when
- All unit tests pass, `toc-offset.pdf` gives its expected chapters, and books without a contents page still get
  fixed chunks.
- Each real book in the test set gives its expected chapter list (titles, order, start line), or a written reason
  why not and a follow-up.

## Separate track: UI for testing (own agent, Sonnet)
Runs in parallel in its own session, touching only `Sources/AudioApp/`. Import a PDF, see what ingest produced
(cover, metadata, ISBNs, pages and lines with fonts), and a Chapters panel that calls `ChapterDetector` once
task 11 lands. It must not edit `Library/Models.swift` or `ChapterDetection/` while tasks 1 and 12 are open.
