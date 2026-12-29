# Design Doc: PDF to Audiobook Mac App

Dec 4, 2026 · George · Online version: https://claude.ai/artifact/NyozYM8ntPy8rQEkX2kGj4

## Overview and goals

A native macOS app, written in Swift, that turns a text PDF into an audiobook: one M4A file per chapter, spoken by the built-in Mac voices, played back in an Audible-style built-in player with a menu bar control. It is a personal tool first, published as source code on GitHub, with the App Store kept possible but not targeted.

**Goals**

- Import a text-based PDF (for example *The Psychology of Money* or *Meditations*) and detect its chapters automatically.
- Let the user confirm or fix the chapters in a chapter review screen before any audio is made.
- Render each kept chapter to its own M4A file, in reading order, and allow listening as soon as the first one is ready.
- Play books in a built-in player that remembers the position in every book, plus a menu bar icon showing the current book and chapter.
- Keep the listening position when the voice changes and the book is rendered again.

**Non-goals for now**

- Scanned PDFs (OCR), multi-column layouts, tables and math.
- Languages other than English.
- Single-file M4B export (planned for a later phase).
- Older macOS versions: the app targets macOS 26 only.
- Syncing to iPhone, cloud features, or App Store distribution.

## Product decisions

These decisions are settled and shape the rest of the design.

| Area | Decision | Why |
| --- | --- | --- |
| Audience | Personal use, source on GitHub | Keeps scope small; App Store stays possible |
| Platform | macOS 26 and later | Newest SwiftUI, SwiftData and speech APIs; no compatibility code |
| Language | English only | One voice per book; no language detection |
| Books | Text-based prose PDFs | Covers the target books; OCR is a later phase |
| Chapters | Auto-detected, then confirmed in a chapter review screen | Detection is sometimes wrong; fixing it before rendering saves hours |
| Output | One AAC `.m4a` per chapter, mono, about 64 kbps | Simple to write, re-render one chapter at a time; about 28 MB per hour |
| M4B | Single-file export with chapter markers, later | Nice to have; built from the per-chapter files |
| Render order | Reading order from the first kept section; a chapter you press play on jumps the queue | Listening can start within a minute or two |
| Speed | Rendered at normal rate; speed changed in the player | Changing speed never needs a re-render |
| Voice | One default voice, optional override per book | Changing it re-renders the book, starting at the current chapter |
| Progress | Saved as chapter + sentence, not as a timestamp | Survives a voice change; enables read-along |
| Audio folder | `~/Audiobooks/<Book>/NN - <Chapter>.m4a`, chosen once | Files are easy to copy elsewhere |
| Sandbox | On from the start | Required for the App Store; cheap now, costly to add later |
| Menu bar | Icon only; popover shows book, chapter and controls | Out of the way when not needed |

## User flows

**First launch**

1. The app asks once for the audiobook output folder (default suggestion: `~/Audiobooks`) and saves the permission.
2. It lists installed English voices and, if no Premium or Enhanced voice is installed, points to System Settings → Accessibility → Spoken Content → Manage Voices.

**Import a book**

1. Drag a PDF onto the window, or use File → Import.
2. The app reads the title, author and cover (first page) and extracts the text.
3. It detects chapters and opens the chapter review screen.

**Chapter review**

1. A list shows each detected section: title, page range, estimated length and an include toggle. Front and back matter (copyright, contents, notes, index) start excluded.
2. The user can rename, merge, split, include or exclude sections, preview the cleaned text and play a 15-second voice sample.
3. Pressing Render saves the chapter list and queues the book.

**Render and listen**

1. Chapters render in reading order from the first included section; a progress bar shows each chapter's state.
2. A chapter becomes playable as soon as its file is finished.
3. Pressing play on a chapter that is not rendered yet moves it to the front of the queue.
4. Control-clicking a chapter offers **Show Removed Text…**: the lines cleanup left out, with page and reason. A double-click opens the line in the Pages tab.
5. A finished chapter also offers **Check Audio…**: the app transcribes the file on the Mac and lists runs of three or more words the audio lacks. It runs only on request, downloads nothing and saves nothing.

**Playback**

1. The player shows cover, book, chapter, a scrubber, play/pause, back 15 s, forward 30 s, previous and next chapter, speed (1.0× to 2.5×) and a sleep timer.
2. Media keys, AirPods controls and Control Center Now Playing work.
3. Closing the main window keeps playback going; the menu bar icon opens a popover with the same core controls.
4. Every book remembers its position, saved as chapter + sentence.

**Change voice**

1. The user picks a new voice for a book; the app warns that the book will be rendered again.
2. Rendering starts with the current chapter, then the rest in reading order.
3. Old audio keeps playing until the new file for that chapter is ready; the position carries over by sentence.

## Architecture and pipeline

The app is a SwiftUI shell over a testable core Swift package; a book moves through eight cached stages, and only chapter review needs the user.

```mermaid
flowchart LR
    A[Import PDF<br/>title, author, cover] --> B[Extract text<br/>PDFKit text + fonts]
    B --> C[Detect chapters<br/>outline + heuristics]
    C --> D[Chapter review<br/>you confirm the list]
    D --> E[Clean text<br/>headers, hyphens]
    E --> F[Synthesize<br/>AVSpeechSynthesizer]
    F --> G[Encode M4A<br/>AAC + metadata]
    G --> H[Player, menu bar<br/>AVPlayer, Now Playing]
    style D stroke-width:3px
```

Everything up to chapter review runs once per import; everything after it runs per chapter, in a background render queue. Each stage caches its output, so fixing one chapter re-runs only that chapter.

### Modules

| Module | Responsibility | Apple frameworks |
| --- | --- | --- |
| App shell | Windows, library grid, settings, menu bar popover (`MenuBarExtra`, window style) | SwiftUI |
| Library | Books, chapters, voices, progress; persisted | SwiftData |
| PDFIngest | Text with font info, title, author, cover image from page 1 | PDFKit |
| ChapterDetector | PDF outline first, then typography and "Chapter N" / "Book One" patterns, then an on-device model as a tie-breaker | PDFKit, FoundationModels |
| TextCleaner | Strip running headers, footers, page numbers, footnotes and code; join hyphenated words and wrapped lines; fix ligatures; drop footnote markers; split sentences (see Cleanup steps) | NaturalLanguage |
| SpeechRenderer | Speak one paragraph at a time into audio buffers; record when each sentence starts | AVFAudio (`AVSpeechSynthesizer.write`) |
| AudioEncoder | Convert buffers to one fixed format, write AAC `.m4a` with title, book, author, track number, cover | AVFoundation |
| RenderQueue | Ordered queue with priority jumps, cancel, resume after quit or crash | Swift concurrency (actor) |
| Player | Playback, speed, skip, sleep timer, saving position as chapter + sentence | AVFoundation, MediaPlayer |

### Cleanup steps

When it is unclear whether text is body or page furniture, it is kept: an extra line read aloud is better than a lost sentence. Every dropped line is recorded with its page and reason.

1. Page furniture: running heads, footers and page numbers. Heading-sized lines stay unless they repeat as a running head or match the chapter title. Epigraphs with their attributions and body-like numbers that the page sequence does not confirm also stay.
2. Footnotes: small text at the bottom of a page, from the first line that starts a note whose number, or whose symbol (`*`, `†`, `‡`, `§`), matches a marker in the chapter's text, or as the lowercase continuation of the previous page's notes. Position decides, not the place in the chapter: notes at the end of a chapter are removed when they are at the bottom of a page, and can still be read when they are higher up or continue on the next page.
3. Code (`CodeFilter`): runs of small or monospace lines that mostly look like code, the e-book's "view code image" links and lines with only symbols. Code is skipped silently. Listings with few signs of code, such as assembly language or long lists of strings, can still be read.
4. Lines are then normalized and joined into paragraphs, hyphens are resolved and sentences are split.

### Technical rules

- The core package (`AudiobookCore`) holds ingest, detection, cleaning, rendering and encoding, with no UI code, so it can be unit-tested against sample PDFs.
- Speech is rendered per paragraph, never per chapter: long utterances stall or use too much memory. Paragraph audio is cached until its chapter file is written.
- The end of a render is the empty buffer the synthesizer sends; every buffer is converted with `AVAudioConverter`, because buffer formats differ between voices.
- Chapter files are written to a temporary file and moved into place when complete, so a half-written file is never played.
- Rendering holds a `ProcessInfo` activity, so App Nap does not slow it down while the window is hidden.
- The sandbox entitlements are App Sandbox, read/write access to user-selected files, and outgoing network connections (for the optional book lookup). The output folder is stored as a security-scoped bookmark.
- `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` connect media keys, AirPods and Control Center.

## Data model and storage

SwiftData holds the library and small state; large data (text, sentence timings, audio) lives in files next to it.

### SwiftData entities

| Entity | Key fields |
| --- | --- |
| `Book` | id, title, author, PDF hash (SHA-256), cover image, voice override, folder name, imported date, last played date, position |
| `Chapter` | id, book, order, title, page range and start/end text offsets, included flag, kind (front matter, body, back matter), render state, audio file name, duration, voice used |
| `Position` (value in `Book`) | chapter id, sentence index, seconds into that sentence |
| `AppSettings` | default voice, output folder bookmark, skip intervals (15 s / 30 s), default speed |

Render state is one of: not queued, queued, rendering (with percent), ready, failed (with message), outdated (voice changed).

### Saving the position as text, not time

- While a chapter renders, the speech marker callback gives the audio time at which each sentence starts. These timings are saved in a small JSON file next to the chapter's cache.
- The player saves the position as chapter + sentence index + seconds into that sentence, every few seconds and on pause.
- On resume, the app looks up that sentence's start time in the chapter's current timings. After a voice change the same sentence is found in the new audio, so the listener loses nothing.
- The same timings drive read-along highlighting.
- Word times are matched to the displayed words in `WordAligner`. The shown text is never changed, so the reader shows what is printed.
- The displayed and spoken words are compared like two versions of a text. Equal words pair up. The words between two pairs belong together. For "He paid $20k for it.", the voice says "twenty thousand dollars", so "$20k" owns all three spoken words and stays highlighted for all of them. Tokens with a digit or "&" are expanded to their spoken form before comparing.
- A displayed word that cannot be matched gets no time, and the same goes for a word the voice does not mark on its own (some voices mark a whole phrase at once). While playing, the previous timed word stays highlighted until the next timed word starts. Before the first timed word of a sentence starts, only the sentence is highlighted.
- When Kokoro's word times cannot be read, the sentences of that call (one or a few) have none and are highlighted as whole sentences. With Apple voices, a paragraph whose word times were lost is spoken again a few times; words still without a time are left out. The rest of the chapter keeps its own. Chapters rendered before word times were added have none until they are rendered again.

### Folder layout

Audio for listening, in the folder chosen at first launch:

```
~/Audiobooks/
  The Psychology of Money/
    00 - Introduction.m4a
    01 - No One's Crazy.m4a
    ...
```

Working data, inside the app's sandbox container (`Application Support`):

```
Library.store                 SwiftData database
Books/<book-id>/
  source.pdf                  copy made at import
  chapters/<chapter-id>.txt   cleaned text
  timings/<chapter-id>.json   sentence start times
  cache/<chapter-id>/         per-paragraph audio until the chapter file is written
```

- The PDF is copied into the container at import, so moving or deleting the original never breaks a book.
- A voice change renders to a new file and replaces the old one only when complete, so playback never hits a missing file.
- Deleting a book asks whether to keep its audio folder.

## Phased roadmap

The work splits into seven phases; Phase 0 proves the risky speech-to-file step first, and after Phase 4 the app can turn a real book into audio and play it.

```mermaid
flowchart LR
    P0[Phase 0<br/>Foundations] --> P1[Phase 1<br/>PDF to chapters]
    P1 --> P2[Phase 2<br/>Library + review]
    P2 --> P3[Phase 3<br/>Rendering]
    P3 --> P4[Phase 4<br/>Player + menu bar<br/>MVP]
    P4 --> P5[Phase 5<br/>Voice + polish]
    P5 --> P6[Phase 6<br/>Later]
    style P4 stroke-width:3px
    style P6 stroke-dasharray: 5 4
```

Each phase ends in something you can run. Phases 0 and 1 are mostly core-package code with tests and little UI.

### Phase 0: Foundations and spikes

- [x] Swift package (macOS 26) with the SwiftUI app target plus the `AudiobookCore` library; Xcode opens `Package.swift` once installed
- [ ] App Sandbox on; first-launch prompt for the output folder, stored as a security-scoped bookmark (entitlements verified; prompt not yet checked on screen)
- [x] Spike: speak one hard-coded paragraph to buffers, encode it to `.m4a`, record sentence start times
- [x] Spike: open three sample PDFs and print their outline and page text
- [x] List installed English voices and their quality

**Done when:** a paragraph becomes a playable M4A with correct sentence timings, using a Premium voice.

**Phase 0 results:** speech-to-file works with every voice tested; the default Samantha voice renders about 80–120 times faster than real time, at about 29 MB per hour. The end of a paragraph is signalled by the synthesizer's finish callback, not the empty buffer, and sentence times come from the first word marker of each sentence. PDF bookmarks and heading-based detection both found every chapter in the generated test PDFs. Still to test: Premium voices and real book PDFs. SwiftData needs full Xcode, so the library is stored as JSON for now.

### Phase 1: PDF to chapters

Phase 1 has three milestones, done in order: detection needs the line records from ingest, and cleanup needs the chapter ranges from detection. The test set grows alongside all three, and each milestone is done only when it passes on the real books. The logic comes from the Phase 0 PDF spike (`Spikes/PDFSpike/RESULTS.md`).

#### Milestone 1.1: PDF ingest

- [x] Shared types: `LineRecord` (text, range, font size, bold, position), `PageText`, `BookMetadata`
- [x] Open and check: try an empty password first, so PDFs with only a permissions (owner) password import normally; a PDF that needs a password to open fails with a clear error, shown later as an in-app alert; flag scanned PDFs (very few characters per page)
- [x] Import into the container: copy the PDF and compute its SHA-256, so the same book is not imported twice
- [x] Metadata, first match wins:
  - Title: the PDF's Title field unless it looks like junk ("Microsoft Word - …", "Untitled", file extensions), then the largest-font text on the first pages, then the tidied filename
  - Author: the PDF's Author field unless it looks like junk ("admin", software names), then a "by …" or name line on the title page, else "Unknown author"
- [x] Online lookup (setting "Look up missing book details online"): find an ISBN in the text (validated by its check digit) and look it up on Open Library; without one, search by title and accept only a close title match. Never blocks or fails an import; runs after it and fills in missing or junk fields
- [x] Cover: thumbnail of the first non-blank page among pages 1 to 3
- [x] Line extraction: per-page lines with font and position; superscript footnote markers removed during extraction

**Done when:** each test PDF produces metadata, a cover and line records, checked by tests.

**Milestone 1.1 results:** done on the synthetic test PDFs; 81 tests pass. `PDFIngestor` runs the steps in order (open and check, copy, lines, metadata, ISBNs, cover); the online lookup is a separate step (`BookLookup`), so an import never waits on the network. Line extraction takes about 0.6 s for 300 pages. Unlabelled ISBN-10s are ignored, because random 10-digit numbers pass their checksum about 1 time in 11. Still to do: the Settings switch and alerts (Phase 2).

**Real-book check** (*The Psychology of Money*, *Courage Is Calling*; run with `AUDIOAPP_REAL_BOOKS=… scripts/test.sh --filter RealBookReport`): both import in under a second, with the right title, author and two ISBNs each from the PDF itself. Two extraction fixes came out of it: drop caps ("W" + "hat forces") and headings split into pieces ("P" + "art I: FEAR") are now joined into one line. Findings for chapter detection: *The Psychology of Money* draws its chapter titles as images, so only its outline names the chapters; *Courage Is Calling* has an outline entry pointing at the blank page before its part page; a heading can lose letters to a ligature ("Th" in "The Call We Fear" comes out as a space), so outline labels beat heading text; neither book has running headers or page numbers; paragraphs start with a gap in one book and an indent in the other.

#### Milestone 1.2: Chapter detection

Detection is a list of strategies tried in order; the first one that gives a result wins. Details: [`MILESTONE-1.2-PLAN.md`](MILESTONE-1.2-PLAN.md).

- [x] Bookmarks first (`OutlineStrategy`) when they are usable: enough entries, in page order, not page labels ("Page 12"), not too coarse. When the printed contents give at least 2× as many sections, the contents win, with a warning
- [x] Printed contents (`TOCStrategy`), with or without page numbers: locate the contents pages, parse the entries (wrapped titles joined, Roman numerals, numberless lists), find each title as a heading line in the body, and learn the page offset from the matches
- [x] Fixed 20-page chunks as the last resort (`FixedChunkStrategy`), titled "Part 1", "Part 2", …, to be fixed by the user in the review screen
- [x] Front and back matter tagged (contents, copyright, notes, index, …) and excluded by default
- [x] Ranges (`RangeBuilder`): each start runs to the next; front matter is its own excluded section; heading-only sections (part pages) merge into the next chapter
- [x] Handoff to cleanup: `ChapterRange` (start, end, heading lines) on `Chapter`; `document.json` saved at import so cleanup never re-extracts; `TextCleaner.clean(document:range:)` stubbed for 1.3

**Done when:** every test book gives its expected chapter list.

**Milestone 1.2 results:** the `toc-offset.pdf` fixture gives exactly its 10 expected sections (front matter, then each chapter with its start line, heading lines and printed page). 251 tests in 20 suites pass with `scripts/test.sh`.

**Real-book check:** both books match their expected chapter lists through bookmarks: *The Psychology of Money* gives its 26 sections and *Courage Is Calling* its 77. The chapter titles in *The Psychology of Money* are images, so only its bookmarks can locate them. *Courage Is Calling*'s printed contents alone also find every listed chapter. Run with `AUDIOAPP_REAL_BOOKS="/path/a.pdf:/path/b.pdf" scripts/test.sh --filter RealBookReport`. The expected files (`<book>.expected.json`) sit next to the PDFs, outside the repo.

**Follow-ups:**
- [x] Speak the bookmark or contents title when the heading in the body is an image or damaged (ligature loss "Th" → U+0000, drop caps)
- [ ] Accept bookmarks titled only with Roman numerals ("I", "II", …) when they form an increasing sequence: today they count as page labels, so a novel bookmarked that way loses its bookmarks and falls back to the contents or fixed chunks
- [ ] Parts not titled Part, Book or Section whose chapters are less than 5 pages apart collapse
- [ ] Books with 8 or fewer chapters whose listed sections are at least 5 pages apart split at the sections, and each chapter title is merged into its first section
- [ ] Read Roman page numbers in single-space form ("Preface xi")
- [ ] Review screen shows detection warnings (merges, dropped levels)
- [ ] When the real heading is missing, a small header that appears on only one page can be taken as the heading, one page late
- [ ] The rule that at least half the contents entries must be found can throw away a mostly right contents when the titles are images (bookmarks cover this for the current real books)
- [ ] The keep-every-level fallback (used when fewer than 1/7 of entries would be kept) can turn sections into chapters in books with few chapters
- [ ] A contents page shifted by more than half an indent step lines up with the wrong level
- [ ] A short-line page right after the contents in the same style (for example an epigraph) is still pulled into the contents
- [ ] A back-matter title numbered with a bare Roman numeral ("I. Index") is still excluded
- [ ] A part page with an epigraph of 3 or more words becomes its own very short chapter; consider merging part pages with under ~30 words into the next chapter
- [ ] A short real line between a part title and its chapter heading (such as a two-word epigraph) is counted as heading and not read
- [x] A running header line inside the Notes section would be read aloud if Notes were included (cleanup, Milestone 1.3)
- [ ] The real-book report pairs duplicate titles greedily, so it can match the wrong one of two same-titled sections

#### Milestone 1.3: Text cleanup

Cleanup uses the saved line positions and fonts to tell page furniture, footnotes and paragraph breaks from body text. Details: [`MILESTONE-1.3-PLAN.md`](MILESTONE-1.3-PLAN.md).

- [x] Running headers, footers and page numbers, found by position and repetition, including running heads that change per page
- [x] Footnote lines removed
- [x] Paragraphs rebuilt from line positions
- [x] Hyphen joining checked against the spell checker, including across page breaks
- [x] Character fixes: ligatures, invisible characters, extra spaces, superscript characters
- [x] Sentence splitting, with long sentences cut at `;` and `,` for speech
- [x] Cleanup stats for the review screen ("removed 14 headers, joined 9 hyphenations")

**Done when:** a cleaned preview of one known chapter per test book reads correctly aloud.

**Milestone 1.3 results:** the pipeline order is select lines → FurnitureFilter → FootnoteFilter → CharacterNormalizer (per line, before paragraphs, so ligatures are expanded before spell checking) → ParagraphBuilder → HyphenJoiner → SentenceSplitter. `BookLayout` is measured once per book by `LayoutProfiler` and saved as `Books/<id>/layout.json`. Cleaned chapters are cached as `Books/<id>/chapters/<chapterID>.clean.json`, and the cache is invalidated when the range, options, title or `TextCleaner.version` change. Chapter 2 of the `cleanup.pdf` fixture (11 pages) matches `cleanup.expected.txt` exactly (17 paragraphs). 408 tests in 29 suites pass with `scripts/test.sh`. PDFKit itself turns NBSP into a space and drops soft hyphens, and expands "fi" but not "ff"/"ffi", so those characters are covered by `CharacterNormalizer` unit tests rather than the fixture.

**Real-book check:** both real books clean with no stray headers, page numbers or odd characters. *Courage Is Calling* has no running heads or page numbers in its text layer; *The Psychology of Money* only has superscript footnote markers removed. So header and page-number rules are proven on fixtures only so far. Tuning fixed: chapter titles now fall back to the detected (bookmark) title when the heading is an image or damaged by ligature loss; a glued opening "I" ("Ispent") gets its space back; verse set at an indent joins until a sentence ends; superscript markers stretching a line box no longer start a paragraph; lines beside a drop cap and centered blocks that wrap mid-sentence are joined; false block quotes fixed; quoted ?/! followed by a lowercase speech tag and list numbers ("2.") stay in one sentence; long chunks also cut at spaced dashes, ellipses and before "(". Run with `AUDIOAPP_REAL_BOOKS="/path/a.pdf:/path/b.pdf" scripts/test.sh --filter RealBookReport`. `AUDIOAPP_PRINT_SENTENCES=1` prints sentence splits, and `AUDIOAPP_RENDER_CLEANED=1` renders the chosen chapter to `.m4a` next to the PDF. Cleaned text is written next to the PDF as `<book>.<chapter-slug>.cleaned.txt` and becomes a regression check once hand-checked and renamed to `.expected.txt`. Still open: hand-checking those files and the listening check, so the "Done when" item is pending the listening check.

**Follow-ups:**
- [ ] Cut long chunks at dashes without spaces ("worth—please hold your breath—…", 323 characters in *The Psychology of Money* ch. 4); needs chunks that can join without a space
- [ ] PDFKit splits "$20k" in *The Psychology of Money* (ch. 7) over three lines with gaps, so "k" becomes its own paragraph
- [ ] Centered verse is still read one line per paragraph; only verse set at an indent is joined (joining centered lines would run attributions into the text)
- [ ] A run of short indented lines with no punctuation is treated as a list, so verse without commas keeps a pause per line
- [ ] Ingest's drop-cap joining could lose the space after an "I" or "A" drop cap that comes as its own line; only a glued opening line is fixed, in cleanup
- [ ] Two-column pages are not handled: the second column looks indented, so each line becomes a paragraph
- [ ] In books that mark paragraphs only by space, a paragraph break exactly at a page end is missed
- [ ] A bare number alone in a header/footer zone is always dropped as a page number, even if it is a real section number
- [ ] A running head that is a shortened chapter title is only caught by position/font rules, not by title matching
- [ ] Header and page-number rules are untested on a real book that has them; add one to the test set

#### Alongside all milestones: test set

- [ ] Synthetic PDFs from the spike, checked in as test fixtures
- [ ] 3 to 5 real books in a gitignored folder, each with an expected-chapters JSON; their tests skip when the file is missing

**Phase 1 done when:** every book in the test set yields the right chapters and clean text, checked by unit tests.

### Phase 2: Library and chapter review

- [ ] SwiftData model for books and chapters
- [ ] Library grid with covers; drag-and-drop and File → Import
- [ ] Chapter review screen: rename, merge, split, include or exclude, text preview
- [ ] 15-second voice sample from the selected chapter

**Done when:** you can import a book, fix its chapter list and find it unchanged after a restart.

### Phase 3: Rendering

- [x] Render queue actor: reading order from the first included section, priority jump, cancel
- [x] Per-paragraph synthesis, format conversion, chapter `.m4a` with metadata and cover
- [x] Sentence timings saved per chapter
- [x] Progress per chapter in the UI; App Nap prevention
- [x] Resume after quit or crash from the last finished paragraph

**Done when:** a whole book renders to per-chapter files, and quitting halfway then reopening finishes the rest.

**Phase 3 results:** details in [`PHASE-3-PLAN.md`](PHASE-3-PLAN.md). `SpeechRenderer` speaks one paragraph at a time into a cached 16-bit CAF (`Books/<id>/render/cache/<chapter>/`), timing sentences by word markers; `AudioEncoder` joins a chapter's paragraphs, with 0.8 s after headings and 0.4 s between paragraphs, into AAC `.m4a` (mono, 22,050 Hz, about 64 kbps) with title, album, artist, track number and cover art; `RenderQueue` (actor) cleans each chapter, saves state after every paragraph, supports Render Next and Stop, and resumes at launch. Sentence timings are saved as `Books/<id>/timings/<chapter>.json`. The app adds Create Audiobook and an Audio status column to the Chapters tab, a progress card in the sidebar, and a Voice card (voice, speed) in Storage & Settings. 448 tests in 34 suites pass. Real-book check with *Courage Is Calling* and Ava (Premium): 72 chapters queued; chapters render at about 10x real time; the app was force-quit in the middle of a 15-minute chapter with 46 paragraphs cached, and on relaunch it reused them, finished that chapter in 10 seconds with contiguous sentence timings, and carried on. Still open: failed statuses are not kept after a relaunch; renamed chapters can leave old `.m4a` files behind (Phase 5 cleanup).

### Phase 4: Player and menu bar (MVP)

- [ ] Player window: chapter list, scrubber, play/pause, back 15 s, forward 30 s, previous and next chapter
- [ ] Speed 1.0× to 2.5× with pitch correction; sleep timer (end of chapter, 15, 30, 60 min)
- [ ] Position saved as chapter + sentence; resume per book
- [ ] Now Playing, media keys, AirPods controls
- [ ] Menu bar icon with popover: cover, book, chapter, progress, controls; playback continues with the window closed
- [ ] Play a chapter that is not rendered yet moves it to the front of the queue

**Done when:** you listen to a whole book over several days using mainly the menu bar and media keys.

### Phase 5: Voice change and polish

- [ ] Default voice in Settings and per-book override
- [ ] Voice change marks chapters outdated and re-renders from the current chapter, keeping the position
- [ ] Error states: failed chapter, missing voice, folder permission lost, disk full
- [ ] Delete a book with or without its audio; clear caches

**Done when:** switching voice in the middle of a book keeps your sentence and never stops playback.

### Phase 6: Later

- [ ] M4B export with chapter markers
- [x] Read-along view that highlights the current sentence and word
- [ ] Bookmarks and notes
- [ ] On-device model to resolve unclear chapter detection
- [ ] Pronunciation fixes per book
- [ ] Scanned PDFs with OCR
- [ ] App Store preparation: icon, notarization, privacy details

## Risks and mitigations

The biggest risk is the speech-to-file step, which is why Phase 0 tests it before anything else is built.

| Risk | Effect | Mitigation | Phase |
| --- | --- | --- | --- |
| Speech-to-buffer quirks: buffer formats differ per voice, the end is signalled by an empty buffer, long text can stall | Broken or truncated chapters | Render per paragraph, convert every buffer, add a per-paragraph timeout and retry | 0, 3 |
| Rendering is slow for long books | Waiting hours before listening | Listen while rendering; playing a chapter moves it to the front; measure speed in the Phase 0 spike | 0, 3 |
| Chapters detected wrongly | Chapters cut in the wrong place | Chapter review screen; test set of real books | 1, 2 |
| Messy extracted text (headers, page numbers, broken words) | The voice reads junk aloud | Cleanup rules, text preview and voice sample before rendering | 1, 2 |
| No Premium or Enhanced voice installed | Robotic-sounding audio | Detect installed voices; link to the download settings | 0, 5 |
| Folder permission lost (folder moved or renamed) | Files cannot be written | Detect a stale bookmark and ask for the folder again | 5 |
| Chapter text edited after rendering | Saved sentence index points to the wrong place | Store a hash of the chapter text with its timings; fall back to the chapter start if it changed | 4 |
| Disk use | Large caches | Delete paragraph audio once the chapter file is written; about 28 MB per hour of finished audio | 3 |

Audio made from purchased books is for personal listening only. The app uploads nothing; the only data it sends is a book's ISBN or title to Open Library, and only while the online lookup setting is on.

## Open questions

None of these block Phase 0; each has a proposed default.

- [ ] App name and GitHub repository name.
- [ ] Which 3 to 5 PDFs make up the test set? Proposed: *The Psychology of Money*, *Meditations*, and one book without a PDF outline.
- [ ] Is 64 kbps mono AAC good enough, or should voices be kept at a higher bitrate?
- [ ] Speed remembered per book, or one speed for all books? Proposed: per book.
- [ ] Length of pauses after headings and between paragraphs. Proposed: tune by ear in Phase 3.
- [ ] When an excluded section is included later, render only that section? Proposed: yes.
- [ ] Open-source license for GitHub. Proposed: MIT.
- [ ] Online book lookup on by default, or off until turned on in Settings?
