# Phase 3 plan: rendering

Dec 6, 2026 · Expands the Phase 3 checklist in `DESIGN.md`.

## Goal

Press **Create Audiobook** on a book and get one AAC `.m4a` per included chapter in the user's audiobook folder,
rendered in reading order, with progress per chapter, sentence timings saved for the player, and a render that
carries on from the last finished paragraph after a quit or crash.

**Done when:** a whole book renders to per-chapter files, and quitting halfway then reopening finishes the rest.

## Approach in one paragraph

The Phase 0 speech spike (`Spikes/SpeechSpike`, results in its `RESULTS.md`) proved the path
`AVSpeechSynthesizer.write` → `AVAudioConverter` → AAC `.m4a`, and found its traps. Production splits that path in
two so it can resume: **SpeechRenderer** speaks one paragraph at a time into a cached CAF file (16-bit PCM) and
times its sentences; **AudioEncoder** joins a chapter's cached paragraphs, with pauses, into one `.m4a` with tags
and cover art. **RenderQueue**, an actor, cleans each chapter (Milestone 1.3 `TextCleaner`, through
`BookImporter`'s cache), drives the two, saves progress after every paragraph, and tells the app what changed.

```
App: Chapters tab ── Create Audiobook ──► RenderModel (@MainActor) ──► RenderQueue (actor)
                                                ▲  RenderEvent stream       │
                                                └───────────────────────────┤ per chapter:
     BookImporter.cleanedChapter ─► [title + paragraphs]                    │
        └─► SpeechRenderer.render(paragraph) ─► render/cache/<ch>/p0007.caf (+ state saved)
        └─► AudioEncoder.assemble(parts) ─► <Output>/<Book>/07 - <Chapter>.m4a
        └─► timings/<ch>.json; cache folder removed
```

## Shared contract (fixed)

All shared types live in `Sources/AudiobookCore/RenderQueue/RenderModels.swift`: `RenderSettings`,
`SentenceTiming`, `ParagraphAudio`, `ParagraphSynthesizing`, `ChapterAudioMetadata`, `AssemblyPart`,
`AssembledChapter`, `ChapterAssembling`, `BookRenderPlan`, `ChapterRenderStatus`, `RenderEvent`, `ChapterTimings`,
`RenderError`. The public signatures in `VoiceCatalog.swift`, `SpeechRenderer.swift`, `AudioEncoder.swift` and
`RenderQueue.swift` are fixed too; only their bodies (and private helpers) change. **Do not change any public
signature or shared type.** If a task truly needs a change, stop and report it instead.

Cached paragraph audio format: CAF, linear PCM, 16-bit signed integer, mono, `RenderSettings.sampleRate`
(22,050 Hz by default). Chapter files: AAC in `.m4a` (`m4af`), mono, same rate, `RenderSettings.bitRate`.

## Tasks

| # | Task | Model | Why that model | Owns (only these files) |
|---|---|---|---|---|
| 1 | Speech: `SpeechRenderer`, `VoiceCatalog` | Opus | Hardest: AVFoundation quirks, callbacks on main, Swift 6 isolation, timing math | `Sources/AudiobookCore/Speech/*`, `Tests/AudiobookCoreTests/SpeechRendererTests.swift`, `Tests/AudiobookCoreTests/VoiceCatalogTests.swift` |
| 2 | Encoding: `AudioEncoder` | Sonnet | Well-defined AVFoundation work with the recipe already proven | `Sources/AudiobookCore/Encoding/*`, `Tests/AudiobookCoreTests/AudioEncoderTests.swift` |
| 3 | Queue: `RenderQueue` + persistence + resume | Opus | Actor state machine, cancellation, crash-safe resume | `Sources/AudiobookCore/RenderQueue/RenderQueue.swift` and new files in that folder (not `RenderModels.swift`), `Tests/AudiobookCoreTests/RenderQueueTests.swift` |
| 4 | App: Create Audiobook, progress, voice setting | Sonnet | SwiftUI wiring against a fixed API | `Sources/AudioApp/*` except `Theme.swift`, `LogoArt.swift`, `PagesTab.swift` |
| 5 | Docs: `DESIGN.md` Phase 3 results, README | Haiku | Short factual edits from a given summary | `docs/DESIGN.md`, `README.md` |

Tasks 1–4 run at the same time against the stubs; task 5 runs after they are merged.

### Rules for every task

- **Work in your own copy of the repo**, never in the original, so a half-written file of another task never breaks
  your build: `rsync -a --exclude .build --exclude build <repo>/ <ws>/`
  where `<ws>` is the workspace path you were given. Build and test there (`swift build`, `scripts/test.sh`).
- When done and green, copy **only the files you own** back into the original repo (same relative paths). Touch
  nothing else there. Do not run builds in the original repo.
- Swift 6 language mode, macOS 26, Command Line Tools only (no Xcode). `scripts/test.sh --filter <Suite>` runs one suite.
- Follow the existing code style: doc comments on public API, small types, no force unwraps outside tests.
- Tests use Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`). Tests that need a real voice skip when
  `VoiceCatalog.bestDefault()` is nil (`.enabled(if:)`).
- Report at the end: files changed, test results (counts), anything left undone, and any contract problem.

### Task 1: Speech (Opus)

Port the spike's proven render path (`Spikes/SpeechSpike/Sources/SpeechSpike/SpeechSpike.swift`: `Renderer`,
`ParagraphConverter`, `ParagraphCollector`, `SynthDelegate`, word-marker timing) into `SpeechRenderer`, and its voice
listing/ranking into `VoiceCatalog`. Read the spike's `RESULTS.md` first; its quirks list is the spec.

- One long-lived `AVSpeechSynthesizer` per `SpeechRenderer`; one utterance per call, `utterance.rate = settings.speechRate`,
  voice from `VoiceCatalog.resolve(settings.voiceIdentifier)` (throw `RenderError.noVoice` when nil).
  Calls are serialized: a second call waits for the first.
- Completion is the delegate's `didFinish` for that utterance, **never** a zero-length buffer; `didCancel` → failure.
- `byteSampleOffset` is in bytes and per internal chunk: absolute frame = frames before the last zero-length
  buffer + offset / bytesPerFrame.
- Convert every buffer with one `AVAudioConverter` per utterance to Float32 mono at `settings.sampleRate`, flush at
  `didFinish`, write to the CAF (16-bit integer file format; `AVAudioFile` converts from the Float32 processing
  format). Write to a temporary file beside `fileURL`, then move it into place.
- Sentence offsets: locate each `Sentence.text` in `paragraph.text` in order (search forward from the previous match;
  if not found, estimate by character position). Its time is the first `.word` marker whose range starts inside it;
  without one, interpolate between neighbours. Output one entry per sentence, monotonic, first ≥ 0, all ≤ duration.
  A paragraph with no sentences (the spoken chapter title) returns no offsets.
- Watchdog: `max(30 s, 0.5 s × words)`; on timeout `stopSpeaking(at: .immediate)` and throw `.speechTimedOut`.
  Late buffers of a stopped utterance must not leak into the next one.
- Task cancellation (`withTaskCancellationHandler`): stop speaking immediately and throw `CancellationError`.
- Keep the callback closures `nonisolated`/`@Sendable` as the spike does, so Swift 6 does not insert main-actor
  checks that trap if delivery ever moves off main.
- `VoiceCatalog`: English voices only, no novelty or Personal voices; rank quality (premium > enhanced > default),
  then family (modern `com.apple.voice.*` > Eloquence > MacinTalk), then en-US, then name. `resolve`: exact
  identifier, else same name + language, else best default. Put the ranking in a pure function over plain values
  so it can be unit-tested without installed voices.
- Tests: ranking and resolve (pure); with a real voice: a 2–3 sentence paragraph renders to a CAF of the right
  format whose duration matches `ParagraphAudio.duration` (±0.05 s), offsets monotonic and count = sentences; a
  title-only paragraph; two renders in a row on one instance; cancellation stops within a second and the next
  render still works.

### Task 2: Encoding (Sonnet)

Implement `AudioEncoder.assemble` (see the `ChapterAssembling` doc comment and the spike's "Encoding approach chosen").

- Stream: for each part write `silenceBefore` seconds of zeros, then the part's audio, reading the CAF in chunks
  (for example 16,384 frames), never whole. Processing format Float32 mono non-interleaved at `settings.sampleRate`;
  if a part has another rate or channel count, convert with `AVAudioConverter`.
- Write AAC with `AVAudioFile(forWriting:settings:commonFormat:.pcmFormatFloat32, interleaved:false)`
  (`kAudioFormatMPEG4AAC`, 1 channel, `settings.sampleRate`, `AVEncoderBitRateKey = settings.bitRate`) to a hidden
  temp file in the destination's folder, `close()` it, then add tags with a passthrough `AVAssetExportSession`
  (`export(to:as: .m4a)`) to a second temp file, then replace the destination atomically
  (`FileManager.replaceItemAt` when it exists, else `moveItem`). Remove temps on every path, including errors.
  Create the destination folder if missing.
- Tags: use the `iTunesMetadata*` identifiers only (not `common*`, which duplicates atoms): song name = title,
  album = book title, artist and album artist = author, track number = `trackNumber`/`trackCount`, cover art
  (with the right PNG/JPEG data type). Verify each one reads back with `AVURLAsset.load(.metadata)`. If one cannot
  be written on this path, say so in the report and leave it out rather than failing.
- `partStartSeconds` and `duration` come from frames written (frames / sample rate).
- Throw `RenderError.encodingFailed` with a useful message on failure.
- Tests (no speech needed: write sine-wave CAFs in 16-bit PCM in a temp folder): duration ≈ sum of parts + silences
  (±0.1 s, AAC priming is covered by gapless info); `partStartSeconds`; tags and cover read back; an existing
  destination is replaced; no temp files left after success or after a failure (missing part file); a 16 kHz part
  is resampled.

### Task 3: Queue (Opus)

Replace the `RenderQueue` stub with the real actor (doc comments in the stub are the spec).

- Per chapter: load the document (`loadDocument`), clean with
  `BookImporter(booksDirectory:).cleanedChapter(document:range:bookID:isBodyChapter: chapter.kind == .body, fallbackTitle: chapter.title)`.
  Speak list = a title paragraph (`CleanedParagraph(text: cleaned.title, sentences: [], isHeading: true)`) followed by
  the cleaned paragraphs with non-empty text. No body text → `.failed` with `RenderError.emptyChapter`.
- Silence before part *i* (*i* > 0): `headingPause` when part *i−1* is a heading, else `paragraphPause`; part 0: 0.
- Working data in `Books/<id>/render/`: the saved plan (+ cover image file) and one state file per chapter: a key
  (settings, chapter range and title, track number/count, `TextCleaner.version`, resolved voice) plus the
  `ParagraphAudio` of each finished paragraph; paragraph audio in `render/cache/<chapterID>/p0000.caf`.
  Save state after each paragraph (atomic writes). On (re)start skip paragraphs whose state entry and file exist
  and whose key matches; a key change throws the chapter's cache away.
- Finished: assemble into `<output>/<sanitized book title>/<NN> - <sanitized chapter title>.m4a` (NN = track number,
  at least two digits; sanitize `/`, `:`, control characters, leading dots, trim, cap length), write
  `Books/<id>/timings/<chapterID>.json` (`ChapterTimings`, absolute = part start + offset, monotonic), delete the
  chapter's cache folder, mark ready (file name + duration in its state) and emit `.ready`.
- Re-enqueueing a plan skips chapters that are ready with the same key and whose file still exists.
- Status/progress: `.queued` when queued; `.rendering(progress:)` = finished paragraphs / paragraphs × 0.95, then 1.0
  after assembly; emit once per paragraph, not more. Errors fail that chapter and move on. No output folder →
  every queued chapter of that run fails with `.outputFolderUnavailable`.
- `prioritize`: move the chapter to the front of the work order; the chapter in progress is interrupted at its next
  paragraph boundary (its finished paragraphs are kept) and resumes later.
- `cancel(bookID:)`: cancel the running task if it belongs to the book, drop its queued chapters (no status for them
  afterwards; ready ones keep `.ready`), keep the cache, and mark the saved plan so `resumeSavedPlans()` skips it.
- Hold `ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason:)` only while working.
- `events()`: fan out to every live stream; remove a continuation when its stream terminates.
- Tests with fakes (a fake synthesizer that writes a tiny file and counts calls; a fake assembler that writes the
  destination file; documents from `Tests/AudiobookCoreTests/DocumentBuilder.swift`): reading order; prioritize;
  cancel; resume after a simulated crash (cancel mid-chapter, new queue on the same folder, `resumeSavedPlans()`:
  only the remaining paragraphs are synthesized); re-enqueue skips ready chapters, settings change re-renders;
  timings are absolute and monotonic; empty chapter fails; file names sanitized; events reach two streams.

### Task 4: App (Sonnet)

Wire rendering into the app (`Sources/AudioApp`), keeping the beige design (`Theme.swift`: `PillButtonStyle`,
`.card()`, `Chip`, colours) and the app's existing structure.

- New `RenderModel` (`@MainActor @Observable`): owns one `RenderQueue` (with `SpeechRenderer()` and `AudioEncoder()`,
  `AppLibraryStore.booksDirectory`, documents loaded with `AppLibraryStore.loadDocument(for:)`), listens to
  `events()`, keeps `[bookID: [chapterID: ChapterRenderStatus]]`, loads statuses for each book on launch, and calls
  `resumeSavedPlans()` at launch. The queue's `outputDirectory` closure is `@Sendable`: give it a small lock-protected
  box that the app updates whenever `OutputFolderStore.folderURL` changes.
- Stable chapter ids: the app re-detects chapters every launch, so build each `Chapter` with a name-based UUID from
  the book id + start + end + heading lines (SHA-256 via CryptoKit, first 16 bytes, version/variant bits set).
- Chapters tab: a **Create Audiobook** primary pill above the table (the included chapters become a `BookRenderPlan`
  with the voice and rate from settings; disabled with a hint while no output folder is set); while rendering,
  "Rendering 3 of 12" with overall progress and a **Stop** pill (`cancel`). A new "Audio" column: queued (clock),
  rendering (small progress bar + %), ready (checkmark + duration), failed (warning icon, message as help).
  Row context menu: "Render Next" (`prioritize`, enqueueing first if needed) and "Show in Finder" for ready chapters.
- Sidebar (`RootView`): while anything renders, a small card like the import card: book title, "Chapter 3 of 12",
  progress bar.
- Storage & Settings: a **Voice** card with a picker of `VoiceCatalog.englishVoices()` (name, language, quality
  badge; default = best), a speech-rate slider (0.4–0.6, default 0.5) and a note on how to install Premium voices
  (System Settings → Accessibility → Spoken Content → System Voice → Manage Voices). Save both in `UserDefaults`.
- Removing a book cancels its render. Keep everything else working (import, detection, pages, overview).
- No automated UI tests; build with `swift build` and fix every warning you introduce.

### Task 5: Docs (Haiku)

After the merge: tick the finished Phase 3 items in `DESIGN.md` and add a short "Phase 3 results" paragraph with the
facts given in the task; update the README status line and layout list.

## Risks

- **Cover art and track number** were not tested in the spike; task 2 verifies them and may drop one with a note.
- **Speech in tests:** the synthesizer works from a CLI (spike), but a machine with no English voice skips those tests.
- **Cache size:** 16-bit PCM at 22,050 Hz is about 160 MB per hour of a chapter in progress; it is deleted as soon
  as the chapter file is written.
- **Stale chapter files:** renaming chapters later can leave old `.m4a` files with the previous names; cleaning them
  up belongs with Phase 5's delete/clear-cache work.
