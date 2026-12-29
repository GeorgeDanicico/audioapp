# CLAUDE.md

Guidance for agents working in this repository. Read "Where to work" first: it maps a requirement to the folder that owns it.

AudioApp is a native macOS 26 app (Swift 6, SwiftUI, Apple Silicon) that turns a text PDF into an audiobook, one `.m4a` per chapter, and plays it in a built-in player with a menu bar control. Everything runs on the Mac; the only network calls are the one-time Kokoro model download from Hugging Face and an optional Open Library lookup.

## Commands

```sh
scripts/test.sh                              # all tests; use this, not `swift test` (it adds the flags needed without Xcode)
scripts/test.sh --filter PositionMapperTests # one suite (type name)
scripts/build-app.sh [--debug]               # builds build/AudioApp.app, ad-hoc signed and sandboxed
scripts/run.sh [--debug]                     # build and open
scripts/make-icons.sh                        # regenerate AppIcon.icns from LogoArt.swift
```

There is no linter. The full test run takes about a minute; some suites use the real speech synthesizer and audio player.

## Design: domain-driven, two layers

| Layer | Target | Rule |
| --- | --- | --- |
| Domain | `Sources/AudiobookCore` | All business rules, models, processing and persistence. No SwiftUI, no windows, no user-facing state. Unit-tested. |
| Application + UI | `Sources/AudioApp` | `@MainActor @Observable` models (use cases) and SwiftUI views. Imports the core; the core never imports it. |

Both are SwiftPM targets in `Package.swift`. If logic can be tested without a window, it belongs in the core.

### Bounded contexts (folders in `Sources/AudiobookCore`)

A book moves through them in this order:

```
PDFIngest -> ChapterDetection -> TextCleaning -> RenderQueue (Speech -> Encoding) -> Playback
                         Library holds the books; Support has shared file helpers
```

| Context | Owns | Entry point | Main models |
| --- | --- | --- | --- |
| `PDFIngest` | Opening and copying the PDF, text lines with fonts, title/author/ISBN, cover. `Lookup/` is the Open Library client | `PDFIngestor`, `BookLookup` | `ExtractedDocument`, `LineRecord`, `BookMetadata` |
| `ChapterDetection` | Finding chapter starts, ranges and kinds. Strategies in order: bookmarks, printed contents, fixed chunks | `ChapterDetector` | `DetectedChapter`, `DetectionResult`, `ChapterRange`, `TextPosition` |
| `TextCleaning` | Removing headers, footers, page numbers, footnotes and code listings (each dropped line is kept in `CleanedChapter.removed` with its reason); joining lines and hyphens; splitting sentences. When it is unclear whether a line is body text, it is kept | `TextCleaner` | `CleanedChapter`, `CleanedParagraph`, `Sentence`, `BookLayout` |
| `Speech` | Voices, rewriting text for the ear, speaking one paragraph to a file, trimming silence, checking finished audio against the text | `VoiceRouter` (picks `KokoroRenderer` or `SpeechRenderer` by voice), `KokoroEngine` (model download and loading), `VoiceCatalog`, `SpeechTextShaper`, `AudioTextCheck` | `VoiceInfo` |
| `Encoding` | Joining paragraph audio into one tagged AAC `.m4a`, loudness | `AudioEncoder` | - |
| `RenderQueue` | Order, priority, cancel and resume of renders; saved progress. **Also owns the contracts** that `Speech` and `Encoding` implement | `RenderQueue` (actor) | `RenderSettings`, `BookRenderPlan`, `ChapterRenderStatus`, `ChapterTimings`, `RenderError` |
| `Playback` | Playing files, mapping time to text position, saving position, sleep timer | `PlaybackEngine`, `PositionMapper`, `PositionStore` | `PlaybackPosition`, `BookPlaybackState` |
| `Library` | The list of books on disk, stable chapter ids | `LibraryStore` | `LibraryBook`, `Chapter` |

### Extension points (protocols)

- `ChapterStrategy`: a new way to detect chapters. Add it to `ChapterDetector.default`.
- `ParagraphSynthesizing`: a new speech engine. It is injected into `RenderQueue` in the app's `RenderModel`.
- `ChapterAssembling`: a new output format or encoder.
- `HTTPFetching`: network access; tests pass a fake.

### Ubiquitous language

Use these words in code, tests and UI text.

- **Book**: one imported PDF. **Document**: its extracted lines.
- **Chapter**: one detected section, with a **kind** (`front`, `body`, `back`). Only **included** chapters are rendered.
- **Detect**: find chapters. **Clean**: turn raw lines into speakable text. **Render**: make a chapter's audio file.
- **Plan**: what to render for one book. **Timings**: when each sentence starts in a chapter file, and when each word starts.
- **Position**: chapter + sentence + seconds into that sentence. Never a plain timestamp.

## Where to work

| Requirement | Start here |
| --- | --- |
| PDF does not open, wrong title, author or cover | `PDFIngest/` |
| Chapters missing, merged or wrongly named | `ChapterDetection/` |
| Header, page number or footnote is read aloud; broken words or paragraphs | `TextCleaning/` |
| Code is read aloud, or text is missing as code | `TextCleaning/CodeFilter.swift` |
| Words are missing from the audio | The chapter's **Show Removed Text…** and **Check Audio…** menu items, then `TextCleaning/` or `Speech/` |
| Removed text list, audio check | `AudioApp/RemovedTextSheet.swift`, `AudioApp/AudioCheckSheet.swift`, `Speech/AudioTextCheck.swift`; menu items in `AudioApp/ChaptersTab.swift` |
| A word or number is read badly | `Speech/SpeechTextShaper.swift` |
| A word highlighted wrongly or at the wrong time | `Speech/WordAligner.swift`, then the voice's renderer in `Speech/` |
| Voices, speech engine | `Speech/`, then the Voice card in `AudioApp/SettingsView.swift` |
| Audio format, tags, loudness, pauses | `Encoding/AudioEncoder.swift`, `RenderQueue/RenderModels.swift` |
| Render order, resume, stop, render status | `RenderQueue/` |
| Advanced Audio settings | `AudioApp/AudioTuning.swift`, `AudioApp/AdvancedAudioSettings.swift` |
| Play, seek, speed, sleep timer, saved position | `Playback/`, then `AudioApp/PlayerModel.swift` |
| Reader: text shown while playing, highlight, auto-scroll | `AudioApp/ReaderView.swift`, then `Playback/PositionMapper.swift` |
| Media keys, Control Center | `AudioApp/NowPlayingController.swift` |
| Library grid, import, alerts | `AudioApp/LibraryModel.swift`, `AudioApp/LibraryView.swift` |
| Book page | `AudioApp/BookDetailView.swift` and its `OverviewTab`, `ChaptersTab`, `PagesTab` |
| Player window, menu bar | `AudioApp/PlayerView.swift`, `AudioApp/MenuBarPopover.swift` |
| Output folder | `AudioApp/OutputFolderStore.swift` |
| Colors, buttons, shared styles | `AudioApp/Theme.swift` |
| App version, permissions | `Resources/Info.plist`, `Resources/AudioApp.entitlements` |

App models are created once in `AudioAppMain.swift` and passed through the SwiftUI environment: `LibraryModel`, `RenderModel`, `PlayerModel`, `OutputFolderStore`.

## Rules that are easy to break

- **Saved files must stay readable.** Books, plans and render state are JSON on users' disks. A new field needs a default when it is missing (`decodeIfPresent`), and that default must reproduce the old behavior. See `RenderSettings`.
- **Cached audio is keyed.** `ChapterRenderKey` decides whether a finished chapter is reused. If cleaning output changes, bump `TextCleaner.version`; if shaping output changes, bump `SpeechTextShaper.version`. If line extraction changes, bump both `LineExtractor.version`, so stored documents are extracted again, and `TextCleaner.version`, so cached text and audio are made again.
- **Chapter ids are stable.** `DetectedChapter.stableID` links renders, timings and positions to a chapter. Changing it orphans users' audio and progress; a test pins it.
- **Speech is rendered per paragraph**, never per chapter. Long utterances stall.
- **Playback speed is applied in the player.** Never render at another speed for it.
- **Write files atomically** (temporary file, then move). JSON goes through `JSONFile`, book folders through `URL.bookFolder`.
- **No SwiftData or other macro plugins from Xcode.** The project must build with Command Line Tools only, so models are Codable structs.
- **The app is sandboxed.** It reaches only its container and folders the user picked (security-scoped bookmark).
- **Swift 6 strict concurrency.** Use actors, `Sendable` values and `Mutex`. Avoid adding `@unchecked Sendable`.

Working data is in the app's container under `Books/<book-id>/` (`RenderStore.swift` documents the layout). Finished audio goes to `<output folder>/<Book title>/NN - <Chapter title>.m4a`.

## Tests

- Swift Testing (`@Suite`, `@Test`, `#expect`), in `Tests/AudiobookCoreTests`, one file per type. Only the core has tests, so put new logic there.
- Build synthetic documents with `DocumentBuilder`; PDFs and expected results are in `Fixtures/`.
- Use fakes for the synthesizer, the assembler and HTTP. Never call the network from a test.
- Never commit real books. `RealBookReport` runs only when `AUDIOAPP_REAL_BOOKS` points to local PDFs.

## Other folders

- `docs/DESIGN.md`: product decisions and architecture. The `*-PLAN.md` files record how each phase was built. Where they disagree with the code (they mention SwiftData, for example), the code wins.
- `Spikes/`: separate throwaway packages. The app does not use them; do not import from them.

## Git

Branch from `main` (`feature/…`, `fix/…`, `docs/…`) and open a pull request. Use an imperative subject line and explain the reason in the body.

Merging to `main` does not publish anything. The owner starts a release by hand with the Release workflow (`.github/workflows/release.yml`), which makes the version tag and the GitHub Release. Do not start it unless asked.
