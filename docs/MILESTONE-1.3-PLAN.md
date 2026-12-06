# Milestone 1.3 plan: text cleanup

Dec 6, 2026 · Expands the Milestone 1.3 checklist in `DESIGN.md`; that section is updated by task 13.

## Approach in one paragraph

A PDF stores lines, not structure: nothing marks a line as a page number, a running header, a footnote or the start
of a paragraph. Cleanup recovers that structure from the line positions and fonts that ingest already saved in
`document.json` (`LineRecord.bounds`, `fontSize`, `isBold`), so it never opens the PDF again. It first measures the
book once (body font, text column, line pitch, which zone lines repeat), then cleans one chapter at a time: drop
page furniture and footnotes, rebuild paragraphs, join hyphenated words, fix characters, and split sentences for
speech. The rules come from the Phase 0 spike (`Spikes/PDFSpike/RESULTS.md`, "Header / footer / page-number
removal" and "Cleanup rules"), which tested them on the synthetic fixtures.

```
ExtractedDocument ─► LayoutProfiler ─► BookLayout (once per book, saved as layout.json)
                                           │
ChapterRange ──────────────────────────────┤
                                           ▼
TextCleaner.clean(document:range:layout:)
   1 select lines in range (skip heading lines, keep them as the title)
   2 FurnitureFilter      drop page numbers, running headers/footers
   3 FootnoteFilter       drop footnote lines, leftover superscripts
   4 ParagraphBuilder     lines → paragraphs (geometry, text fallback)
   5 HyphenJoiner         "infor-" + "mation" → "information", across pages too
   6 CharacterNormalizer  ligatures, invisible characters, spaces
   7 SentenceSplitter     NLTokenizer sentences, long ones cut into speech chunks
   8 CleanupStats         counts and warnings for the review screen
                                           ▼
                                    CleanedChapter ─► SpeechRenderer (Phase 3)
```

Rules that hold everywhere:
- Every filter step records what it removed and why (line position + reason), so stats, warnings and the review
  screen can show it, and a wrong removal can be traced.
- When unsure, keep the text. Reading a stray header aloud is a small annoyance; silently dropping a sentence of the
  book is worse.
- Cleanup is deterministic: the same document, range and layout always give the same sentences in the same order.
  The saved position is chapter + sentence index, so a re-clean must not shift sentences.
- Every rule is measured against `BookLayout` (body font, column, pitch), never against fixed point values, except
  the small minimums the spike found.
- No step needs line positions to run: when `bounds` is nil, each step falls back to a text-only rule and adds a
  warning.

## How models are assigned

| Model | Used for |
|---|---|
| **Haiku** | Mechanical, fully specified work with little judgment: character maps, small pure functions, test helpers, stats, docs |
| **Sonnet** | Standard implementation from a clear spec, with tests: profiling, filters with fixed rules, NL APIs, persistence, harnesses |
| **Opus** | Open-ended heuristics where trade-offs decide quality: running heads, paragraph breaks, real-book tuning |

## Tasks

| # | Task | Kind | Model | Depends on |
|---|---|---|---|---|
| 1 | Cleanup types, pipeline skeleton, `CleanedChapter` v2 | API / scaffolding | Sonnet | – |
| 2 | `DocumentBuilder` extensions for layout tests | Test infrastructure | Haiku | – |
| 3 | Fixture PDF `cleanup.pdf` with every cleanup case | Test fixtures | Sonnet | – |
| 4 | `LayoutProfiler`: body font, column, pitch, zones | Measurement | Sonnet | 1, 2 |
| 5 | `FurnitureFilter`: page numbers, repeated and per-page running heads | Core heuristic | **Opus** | 1, 2, 4 |
| 6 | `FootnoteFilter`: footnote lines and leftover superscripts | Heuristic with fixed rules | Sonnet | 1, 2, 4 |
| 7 | `ParagraphBuilder`: lines → paragraphs | Core heuristic | **Opus** | 1, 2, 4 |
| 8 | `HyphenJoiner`: spell-checked joins, across pages | Algorithm | Sonnet | 1 |
| 9 | `CharacterNormalizer`: ligatures, invisible characters, spaces | Pure function | Haiku | – |
| 10 | `SentenceSplitter`: sentences and speech chunks | NL API + algorithm | Sonnet | 1 |
| 11 | Assembly, `CleanupStats`, end-to-end and persistence | Integration | Sonnet | 3–10 |
| 12 | Real-book cleanup report, then tuning on real PDFs | Evaluation / tuning | Sonnet → **Opus** | 11 |
| 13 | Update Milestone 1.3 in `DESIGN.md` | Docs | Haiku | 12 |

Parallel after task 1: tasks 2, 3, 8, 9 and 10 touch separate files and can run at the same time (2, 3 and 9 do not
even need task 1). Task 4 waits for 2. Tasks 5, 6 and 7 wait for 4 and can then run side by side. Task 11 joins
everything. Task 12 needs the real PDFs.

### 1. Cleanup types and pipeline skeleton — Sonnet
Files: `Sources/AudiobookCore/TextCleaning/CleanupModels.swift`, `TextCleaner.swift`.
- `BookLayout { bodyFontSize, columnLeft, columnWidth, linePitch, topZone, bottomZone, runningHeadKeys, pageCount }`,
  `Codable` (saved per book so chapters clean without re-profiling).
- `RemovedLine { position: TextPosition, text, reason: RemovalReason }` with reasons `pageNumber`,
  `runningHeader`, `runningFooter`, `footnote`.
- `CleanedChapter` v2: `chapterID`, `title` (from the heading lines, or the chapter title when the heading is an
  image), `paragraphs: [CleanedParagraph]`, `stats: CleanupStats`, `warnings: [String]`.
  `CleanedParagraph { text, sentences: [Sentence], startsAfterHeading: Bool }`;
  `Sentence { index (chapter-wide), text, chunks: [String] }`.
- Keep `text` as a computed property so `ChapterHandoffTests` and the UI keep working.
- `TextCleaner.clean(document:range:layout:)`; the old `clean(document:range:)` profiles on the fly and calls it.
- Each step is a small `struct` with one function, so steps can be tested alone and reordered.
Done when: it compiles, the pipeline with pass-through steps reproduces today's stub output, tests pass.

### 2. DocumentBuilder extensions — Haiku
`Tests/AudiobookCoreTests/DocumentBuilder.swift`: page size per page; per line x, y, width, font size; helpers for
"body paragraph of N lines at pitch P", "indented first line", "header at top", "page number at bottom",
"footnote block in small font". Every cleanup unit test uses it, so no PDF is needed.

### 3. Fixture PDF — Sonnet
Extend `Spikes/PDFSpike/Sources/MakeFixtures` to write `cleanup.pdf` and `cleanup.expected.txt` (the hand-checked
cleaned text of chapter 2, one paragraph per block) into `Tests/AudiobookCoreTests/Fixtures/`. At least 8 pages,
two chapters, with: a book title header on left pages and the chapter title as header on right pages; page numbers
in three styles (`12`, `- 12 -`, Roman in the front matter); a footnote with a superscript marker; a word hyphenated
at a line end, one at a page end, and a real compound ("self-evident") split at a line end; ff/ffi ligatures as code
points; a soft hyphen and a non-breaking space; paragraphs marked only by indent, only by extra gap, and a paragraph
whose last line is full width; a 300-character semicolon-heavy sentence; a section heading inside chapter 2.

### 4. LayoutProfiler — Sonnet
`ExtractedDocument → BookLayout`, run on body pages only (skip the first and last few pages, which are mostly
front and back matter).
- Body font: `document.bodyFontSize` (already computed at ingest).
- Column: median left edge and the 90th-percentile line width of body-font lines.
- Line pitch: median gap between consecutive body-font lines on the same page.
- Zones: top and bottom 9% of the page height.
- Running-head keys: normalize zone lines (lowercase, drop digits and punctuation, collapse spaces); a key repeated
  on ≥ 50% of pages, or on ≥ 3 pages and ≥ 25% of pages, is a running head. Disabled under 4 pages.
Tests: mixed page sizes, alternating left/right headers, a book with no headers, a 3-page document.

### 5. FurnitureFilter — Opus
Decide for each zone line whether it is a page number, a running header or footer, or real text.
- Page numbers in a zone are always dropped: `12`, `- 12 -`, `Page 12`, `12 | Title`, Roman numerals.
- Lines whose key is in `layout.runningHeadKeys` are dropped.
- Running heads that change per page (chapter or section titles), which the spike could not catch: drop a top-zone
  line that equals the current chapter title (via `TitleNormalizer`) or a section title seen elsewhere as a heading;
  or that sits in the same zone band as a page number on that page; or that is smaller or in a different font from
  body text and followed by a gap larger than the line pitch.
- Must not drop: the first body line on a chapter's opening page (often in the top zone because the heading pushes
  it there, or because the page has no header), a one-line last paragraph near the bottom, a body line that happens
  to repeat (a refrain). Check each candidate against "is it in body font, aligned to the column, and close to the
  next body line?".
- Also covers the 1.2 follow-up: a running header inside the Notes section.
Tests with task 2's builder for each rule and each "must not drop" case.

### 6. FootnoteFilter — Sonnet
- Footnote block: lines with font < 0.85 × body, in the lower 40% of the page, below the last body-font line, and
  usually after a gap or a short rule. Drop the whole block.
- Only inside body chapters: never applied to front or back matter (the spike classified a copyright page as all
  footnotes).
- Leftover markers: Unicode superscript digits (U+00B9, U+00B2, U+00B3, U+2070–2079) right after a letter or
  punctuation are removed. Markers already removed at ingest are counted from `removedFootnoteMarkers`.
- Plain digits after a word in body font ("text.12") are kept and counted as a warning; they cannot be told apart
  from real numbers.
Tests: footnote block, small-print body page (kept), marker cases.

### 7. ParagraphBuilder — Opus
Join the remaining lines into paragraphs. Start a new paragraph when:
- the gap to the previous line is more than 1.35 × line pitch;
- the line is indented by more than max(6 pt, 0.6 × font size) from the column's left edge;
- the previous line is short (under 85% of the column width) and ends with sentence punctuation or a closing quote;
- a heading line (larger or bold, short) is next to it; such a line becomes its own paragraph marked as a heading,
  so the renderer can pause around it.
Also:
- Across a page break, continue the paragraph unless the new page's first line is indented, or the last line of the
  previous page was short and ended a sentence.
- Centered lines (epigraphs, poems) keep their line breaks as sentence-ending pauses rather than being run together.
- Block quotes (indented on both sides) become their own paragraph.
- Fallback without bounds: new paragraph after a line ending with sentence punctuation when the next line starts
  with a capital letter; add a warning.
Tests: each break signal alone, full-width last line, paragraph across pages, indented page start, centered lines,
block quote, no bounds.

### 8. HyphenJoiner — Sonnet
Runs on the lines of a paragraph before they are joined, so page breaks are already handled.
- A line ending in `-` (or U+2010) followed by a line starting with a lowercase letter is a candidate.
- Join without the hyphen when `NSSpellChecker` accepts the joined word, keep the hyphen when it accepts both parts
  but not the joined word ("self-" + "evident"), otherwise join unless the first part is a known compound prefix
  (self, well, non, co, ex, all, half, cross, long, short, high, low, ...).
- Use the book's language (from metadata) for the spell checker, falling back to English; cache results per word
  pair.
- Hyphens inside a line, em/en dashes, and a hyphen before an uppercase word are left alone.
Tests: "infor-mation", "self-evident", unknown name ("Parmu-larius"), page-end case, dashes, a cache hit.

### 9. CharacterNormalizer — Haiku
Pure function, table-driven tests.
- Ligatures by explicit map (U+FB00–FB06 → ff, fi, fl, ffi, ffl, st, st). No NFKC.
- Remove soft hyphen (U+00AD), zero-width characters (U+200B–200D, U+FEFF), and U+0000 (the spike's ligature
  loss); turn NBSP, thin and other Unicode spaces into a normal space; line and paragraph separators
  (U+2028/2029) into a space.
- Collapse runs of spaces; trim.
- Straight quotes and apostrophes are left as they are (voices read both styles the same).

### 10. SentenceSplitter — Sonnet
- `NLTokenizer(unit: .sentence)` per paragraph, with the book's language; trim each sentence.
- Chunks for speech: a sentence over ~200 characters is cut at `;`, then `:` and `—`, then `,` (never inside
  quotes or parentheses when a better cut exists), aiming at 80–200 characters per chunk. A sentence with no cut
  point stays whole.
- Sentence indexes count across the whole chapter, starting at 0, in reading order.
- Abbreviations ("Mr.", "e.g.", "p. 12") must not end a sentence; add a regression test for each one found.
Tests: short paragraph, 300-character semicolon sentence, abbreviations, quote ending a sentence, determinism
(same input twice gives equal output).

### 11. Assembly, stats and persistence — Sonnet
- Wire steps 2–7 of the diagram into `TextCleaner.clean(document:range:layout:)`.
- `CleanupStats { headersRemoved, footersRemoved, pageNumbersRemoved, footnoteLinesRemoved, markersRemoved,
  hyphensJoined, hyphensKept, charactersFixed, paragraphs, sentences, chunks }` plus a one-line summary for the
  review screen ("removed 14 headers, joined 9 hyphenations").
- Warnings: no line positions, many removals on one page (more than a third of its lines), plain digits after
  words, very long chunks left.
- Save `BookLayout` as `Books/<id>/layout.json` at import (old books without it profile on first clean) and cached
  cleaned chapters as `Books/<id>/chapters/<chapterID>.clean.json`, invalidated when the range changes.
Done when: chapter 2 of `cleanup.pdf` equals `cleanup.expected.txt` exactly, the old fixtures give sensible text,
and `ChapterHandoffTests` still pass.

### 12. Real books — Sonnet, then Opus
Sonnet: extend `RealBookReport` to print, for one chosen chapter per book, the stats, the removed lines with their
reasons, the first 3 paragraphs and the longest chunk; compare with `<book>.<chapter>.expected.txt` next to the PDF
when present (diff by paragraph). Also add a command to render that chapter to an `.m4a` with the speech code from
the spike, for the listening check.
Opus: run on the real PDFs, decide which failures are worth fixing, tune thresholds, add a unit test for each fixed
case, and record unfixed ones as follow-ups.

Outcome (Dec 6): both real books now clean with no stray headers, page numbers or odd characters after tuning on the real PDFs. The fixes cover chapter titles that fall back to the bookmark title, a glued opening "I", verse at an indent, superscript markers that started false paragraphs, lines beside drop caps, false block quotes, speech tags after ?/!, and long chunks cut at spaced dashes, ellipses and before "(". The unfixed cases are recorded as follow-ups in `DESIGN.md`, and the listening check is still pending.

### 13. DESIGN.md — Haiku
Tick the Milestone 1.3 checklist, add the results paragraph and follow-ups, link this file.

## Milestone done when
- All unit tests pass and chapter 2 of `cleanup.pdf` matches its expected text.
- One known chapter per real book matches its expected text, or each difference is written down as a follow-up.
- That chapter, rendered and listened to, reads correctly aloud: no page numbers, headers or footnotes spoken, no
  broken words, natural pauses between paragraphs.

## Separate track: cleaned preview in the test UI (own agent, Sonnet)
Runs in parallel in its own session, touching only `Sources/AudioApp/`. In the Chapters panel, show the cleaned text
of the selected chapter next to the raw lines, with removed lines struck through and colored by reason, the stats
line, and a "Speak" button that reads the cleaned chapter with `AVSpeechSynthesizer`. Uses only the public API from
task 1; must not edit `TextCleaning/` while tasks 1 and 11 are open.
