# PDFSpike results (Phase 0)

Goal: measure how much chapter structure and clean text PDFKit gives us for text PDFs.
Environment: Command Line Tools only, Swift 6.3.3, macOS 27.2, Apple Silicon.

IMPORTANT caveat: the fixtures are synthetic (generated with Core Graphics / Core Text, public-domain Meditations
text). They prove the pipeline and expose PDFKit behaviour, but they are much cleaner than real publisher PDFs.
Run the tool on real books before locking in thresholds (see "Running it on your own books").

## Layout

```
Package.swift
Sources/MakeFixtures/main.swift   fixture generator (Core Graphics PDF context + Core Text)
Sources/PDFSpike/                 CLI: Extract / Outline / Chapters / Cleaning / main
fixtures/with-outline.pdf         10 pages, real outline (nested), alternating running headers, footnotes, ligatures
fixtures/no-outline.pdf           6 pages, "CHAPTER n" + title headings, chapters starting mid-page, hyphenation
fixtures/metadata.pdf             1 page, Title/Author document attributes
output/                           cover PNGs + <name>.json written by the CLI
```

Note: `with-outline.pdf` is 10 pages, not 12 (the text fits). All requested features are present.

## Running it

```
swift run MakeFixtures                      # regenerates fixtures/ (only needed once)
swift run PDFSpike fixtures/with-outline.pdf fixtures/no-outline.pdf fixtures/metadata.pdf --json
swift run PDFSpike ~/path/book.pdf          # your own book
```

Options: `--json` (writes `output/<name>.json`), `--out DIR`, `--chapter N` (which chapter to preview; default is the
first "Book/Chapter/Part" chapter), `--lines N` (number of pages whose per-line font dump is printed; default all pages
if <= 15 pages, otherwise 5). PDFKit prints noisy `attributedStringScaled count: 1` lines on stderr for every page;
use `2>/dev/null` to hide them. Run from the package directory (output goes to `./output`).

## What PDFKit gives reliably

| Thing | Verdict |
|---|---|
| Page count, `isLocked`, `isEncrypted`, `allowsCopying` | Reliable. Try `unlock(withPassword: "")` first (owner-locked PDFs often open with an empty password). |
| Title / Author (`documentAttributes`) | Reliable when present. Absent in `no-outline.pdf` (returns nil). Real-book metadata is often junk ("Microsoft Word - ch1.docx"); treat as a hint only. |
| `page.string` and `page.attributedString.string` | Identical length on every page tested, so offsets are interchangeable. Use the attributed string. |
| Per-run font (`NSFont`) in `attributedString` | Reliable: size, name, bold via symbolic traits or name. Heading size (26/24/16/22 pt) vs body (12 pt) was exact. No colour/position info per run. |
| Line geometry | `page.selection(for: NSRange).bounds(for: page)` gives a precise bounding box per line. This is what makes header/footer zones, paragraph breaks, indents and outline mapping work. No positions come from the attributed string itself. |
| Outline tree | `outlineRoot` read works for nested outlines, label + destination page. |
| Cover | `page.thumbnail(of:for:)` at 600 px tall works (463x600 PNG). |
| Scanned PDFs | `page.string` is empty / tiny; the CLI warns. Needs OCR (Vision) in production. |

## Gotchas found

1. PDFKit cannot WRITE outlines. `PDFDocument.outlineRoot = ...; write(to:)` silently drops the outline (verified by
   reloading). The fixture generator writes the outline through `CGPDFContextSetOutline` instead (destinations are a
   one-based page number + rect, not named destinations).
2. Core Graphics always writes outline destinations as `/FitR`. PDFKit reports the destination POINT of `/FitR` (and
   `/Fit`, `/FitH` without top, or XYZ with null top) as `(3.4e38, 3.4e38)` = unspecified. Only `/XYZ left top zoom`
   yields a real point. Real books mix both. The fixture generator patches the bytes to `/XYZ` for all entries except
   "Index" so both paths are covered. Production code must handle "page known, y unknown".
3. Destination point is the top-left of the target region, ABOVE the heading glyphs (here +3 pt over the heading top),
   not on them. Mapping must look for text at or just below the point.
4. `page.characterIndex(at:)` returns `NSNotFound` (`Int.max`), not -1, when the point is not on a glyph. A naive
   `>= 0` test returns garbage offsets (it returned end-of-page offsets for us). It also sometimes returns the newline
   immediately BEFORE the glyph under the point (index 11 for the heading starting at 12). Skip forward over
   whitespace/newlines, then snap to the line start.
5. PDFKit expands some ligatures itself but not all: U+FB01 "fi" and U+FB02 "fl" came out as plain "fi"/"fl"
   (Times); U+FB00 "ff" and U+FB03 "ffi" came through as the ligature code points. Always run an explicit ligature map.
   (Behaviour depends on the font's ToUnicode CMap, so real books may differ.)
6. Reading order: PDFKit returned our single-column pages in the content-stream order, which matched visual order.
   Footnote text came after the body, header first, page number last. Multi-column layouts were not tested
   (the brief dropped `two-column-ish.pdf`); expect interleaving problems there. Use line bounds (minX/midY) to
   re-sort if needed.
7. Whitespace: lines come back without trailing space; hard-wraps are bare `\n`; a Core Text line separator
   (U+2028) inside a paragraph also became `\n`. Superscript digits drawn as real digits in a smaller font arrive as
   ordinary digits glued to the word ("Epictetus1") with a smaller font size in the run - only detectable via the
   attributed string. Unicode superscripts (U+00B2) arrive as is.
8. The page-top header zone and page-number lines are ordinary lines; nothing marks them as artifacts.
9. Footnote detection by "smaller font + lower 40% of page" also catches small-print pages (the copyright page was
   classified as all footnotes). Harmless for front matter, but do not use it blindly on small-type body text.
10. `PDFDocument` and `NSSpellChecker` are main-actor / AppKit; the CLI ran fine on the main thread without an
    NSApplication. `NSSpellChecker.checkSpelling` works in a plain CLI.

## Outline -> text offset mapping

Method A (recommended, used for the chosen offset): take the lines of the destination page that have bounds and are
not header/footer; pick the line with the highest vertical centre that is `<= dest.y + 6 pt`. If the y is unspecified,
take the first non-header line of the page. Offset = that line's start in the page text. Preview is the next 60 chars.

Method B: `page.characterIndex(at:)` probing downward from the destination at three x offsets, skipping
newlines, snapped to the line start. Only works when the point is over glyphs and x is chosen well.

Accuracy on `with-outline.pdf` (10 outline entries, nested): all 10 map to the correct page. For the 9 XYZ entries
with a real point, method A is correct 9/9 and method B agrees on 8/9 (the probe missed the centered title page
heading because the fixed x probes did not hit a glyph). "Index" (a `/FitR` entry, y unspecified) maps correctly via the
first-non-header-line fallback. The label matches the text at the offset for every entry except the synthetic
"Title Page" and the parent grouping node "The Meditations" (whose label is not in the text, expected).
The parent and its first child ("The Meditations" / "Book One") resolve to the identical position; they are
de-duplicated keeping the deepest entry.

## Heuristics on `no-outline.pdf`

Result: 7 of 7 chapters found at the correct offsets, including the three that start mid-page (CHAPTER 2, 3, 5 and
the Epilogue); the title page and the repeated "MEDITATIONS" header were not reported. "CHAPTER n" and the following
subtitle line were merged into one title ("CHAPTER 1 - What I Owe to Others").

Scoring that worked: large font (> body * 1.2) +2, bold +1.5, `^(chapter|book|part|...) (n|roman|word)` +3,
`^(introduction|prologue|epilogue|...)` +2.5, ALL CAPS within the first two body lines +1, first body line of the page
+0.5; accept groups with score >= 3 that are styled or regexed; merge adjacent heading lines; reject candidates on a
short first page (title page); drop regex-only candidates when 4+ appear on one page (table of contents guard).
Also ran on `with-outline.pdf` with the outline ignored: found Contents, Introduction, Book One..Four, Notes, Index
(8/8, plus correct front/back kind tagging) - so the heuristics are a decent fallback even when an outline exists.

Weaknesses (not exercised by synthetic fixtures): chapters whose heading is the same size as body text (small caps,
drop caps), headings as images, "1" / "I" bare numerals as chapter markers, subtitles in a different font, books where
running heads are chapter titles (they look like headings if outside the header zone), and TOC pages without leaders.

## Header / footer / page-number removal

Zone = top/bottom 9% of the page by line bounds. Rules:
- page-number lines in a zone (`12`, `- 12 -`, `Page 12`, roman numerals) are always dropped (8/8 and 5/5 in fixtures);
- a normalized (lowercased, digits and punctuation removed) zone line repeated on >= 50% of pages is a running
  header/footer;
- secondary rule: repeated on >= 3 pages and >= 25% of pages. This was needed because `with-outline.pdf` alternates
  verso "MEDITATIONS" (3/10 pages) and recto "Marcus Aurelius - George Long, translator" (4/10 pages); neither
  reaches 50%. The pure 50% rule would have missed both. `no-outline.pdf` (same header on 5/6 pages) used the 50% rule.
- detection is disabled for documents with < 4 pages (every line would be 100% repeated).
Not handled: running heads that vary on every page (chapter title or section title), because they never repeat. They
sit in the zone and look like normal text; a production rule should drop any top-zone line on a page that also has
a page number in the same zone band, or that exactly equals a chapter title.

## Cleanup rules: what worked / what failed

Worked (verified in the preview output):
- Drop header/footer/page-number lines (geometry + repetition).
- Drop footnote lines (font < 0.85 * body, lower 40% of page): footnote body 2 lines dropped in Book One.
- Footnote markers: superscript runs (digits, font < 0.8 * line font, directly after a non-space) removed at line
  build time from the attributed string ("Epictetus1," -> "Epictetus,"); Unicode superscripts
  (U+00B9/B2/B3/2070-2079) after a letter or punctuation removed by regex ("unsocial.2" case).
- Hyphenation: join `-` at end of line + next line starting with a lowercase letter, but verify with
  `NSSpellChecker`: "infor-" + "mation" -> "information" (joined), "self-" + "evident" -> "self-evident" (hyphen kept,
  because "selfevident" is not a word). Genuine hyphenated words inside a line ("busy-body") are untouched.
- Hard-wrap joining into paragraphs using geometry: new paragraph when vertical gap > 1.35 * median line pitch, or
  first-line indent > max(6 pt, 0.6 * font size) versus the page's left margin, or the previous line is short (< 85%
  of the text width) and ends with sentence punctuation, or a heading line is adjacent. 6/6 paragraphs correct in
  Book One, 3/3 in Book Two.
- Ligatures: explicit map FB00-FB06; avoids NFKC side effects (NFKC would turn superscript 2 into 2, fractions into
  `1<U+2044>2`, etc.). Also removes soft hyphen, zero-width chars, NBSP/thin spaces; collapses double spaces.
- Chapter heading lines are stripped from the body and returned separately as the title (good for announcing
  "Book One" before narration).
- `NLTokenizer(unit: .sentence)`: sensible sentence splits (Book One: 10 sentences, Book Two: 5); semicolon-heavy
  Marcus Aurelius sentences stay whole, which is good for TTS chunking but means some sentences are very long
  (200+ chars): production must further chunk long sentences at `;` / `,` for the TTS engine.

Failed / known limits:
- The only hyphen-join test cases are the two in the fixtures; a spell checker is language-specific (English only here)
  and names/technical words ("Parmularius") can mis-decide. Fallback when unsure: keep hyphen only if the joined word
  is not valid AND the prefix is a known compound start; otherwise join.
- Paragraph detection depends on bounds being available. Without bounds the fallback (short line + terminator +
  next line capital) is much weaker.
- Footnote digits that are NOT in a smaller font (inline numerals after a word, e.g. "text.12") cannot be told
  apart from real numbers.
- Section headings inside chapters are treated as paragraph breaks only; they are not marked for TTS pauses yet.
- Justified text, drop caps, two columns, sidebars, tables, and pull quotes were not tested.

## Recommendations for the production modules

### PDFIngest
- Open with `PDFDocument(url:)`; if locked, try empty password, else surface a clear error. Detect scanned PDFs when
  chars/page is tiny (< ~50 on most pages) and route to a Vision OCR path.
- Extract per page once into an immutable struct: attributed string, page size, and per-line records
  (range, text, dominant font size, bold flag, bounds, superscript runs removed). Cache bounds lookups (they cost one
  `selection(for:)` call per line; 300 pages is fine, but do it off the main thread where PDFKit allows).
- Keep the cover as `page.thumbnail` of page 0 (or the largest image on page 0 for books where page 0 is a blank
  half-title); store title/author from `documentAttributes` only after sanity checks (reject names ending in .docx/.indd,
  "Untitled", and use the first large-font line on page 0 as fallback).
- Do not rely on PDFKit to write outlines (if the app ever exports PDFs).

### ChapterDetection
Strategy: outline first, heuristics second, always validated.
1. Read outline; flatten leaf entries, resolve page + (optional) point; map to a text offset with method A; de-duplicate
   identical starts keeping the deepest; sort by (page, offset). Treat y-unspecified as "start of page, first
   non-header line".
2. Validate: >= 3 usable entries and >= 2 distinct pages; labels roughly match the text at the offset (keep the outline
   anyway when they do not - publishers often use different labels - but flag it). Ignore entries without a page.
3. If invalid or absent, run the heuristic scorer on all pages (scoring above) with header/footer lines excluded and a
   TOC guard; score >= 3 = chapter boundary; keep the score per chapter as a confidence value.
4. Also run heuristics when an outline exists and the outline is suspiciously coarse (one "Part" entry with 20 chapters
   in it or fewer than 4 entries for a 200-page book); cross-check, and offer the merged list in the UI.
5. Classify each chapter `front | chapter | back` by title regex (contents, copyright, dedication, index, notes,
   acknowledgements, about the author...). Default the UI to generating only `chapter` items; let the user toggle the
   rest.
6. Always give the user a chapter review screen with start-text previews (the 60-char preview was enough to
   spot a wrong mapping at a glance) and the ability to merge/split/rename. Detection will never be perfect.
7. Chapter text range = [start, next start) in (page, offset) space; the last chapter ends at the end of the doc;
   drop chapters with < ~100 clean chars.

### TextCleaning
Pipeline order (all operating on line records, not on the flat string): drop page-number and header/footer lines
-> drop footnote lines -> remove superscript marker runs -> strip the leading heading lines into `title` -> group into
paragraphs with geometry -> join lines (hyphen rule with spell check) -> normalize ligatures/whitespace/unicode
superscripts -> sentence split with `NLTokenizer` -> chunk long sentences for TTS.
Additional rules to add once real books are tried: dehyphenate across page boundaries (supported implicitly because lines
are chained across pages), strip bracketed citation numbers (`[12]`), collapse repeated spaces from justified text,
convert `\u{2014}`/`\u{2013}` pauses, expand a configurable abbreviation list for TTS, and optionally drop "Figure/
Table" captions. Make every rule a toggle and record stats (like `CleanStats`) so the UI can show "removed 14 headers,
3 footnotes, joined 9 hyphenations" and the user can see what happened.

## Running it on your own books

```
cd Spikes/PDFSpike
swift run PDFSpike ~/path/book.pdf --json 2>/dev/null | less
swift run PDFSpike ~/path/book.pdf --lines 20 --chapter 5
```
What to look at first: the "Outline" block (does every entry have `labelMatch=true`?), "Repeated header/footer lines"
(did it find your running heads?), "Chosen strategy" (outline or heuristic, and the chapter list with clean char and
sentence counts), then the cleaned preview of a chapter you know well. `output/<name>.json` has the full structure and
`output/<name>-cover.png` is the extracted cover. Please report back (or paste) any book where the chapter list or the
cleaned text looks wrong: those are the cases that should drive the production thresholds.
