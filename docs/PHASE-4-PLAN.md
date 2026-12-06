# Phase 4 plan: player and menu bar (MVP)

Dec 6, 2026 · Expands the Phase 4 checklist in `DESIGN.md`.

## Goal

Play a rendered book in a player window and from the menu bar. It has speed and a sleep timer, works with media keys,
AirPods and Now Playing, and resumes every book where you left it. The position is saved as chapter + sentence,
so it survives a later voice change.

**Done when:** you listen to a whole book over several days using mainly the menu bar and media keys.

## What exists after Phase 3

- `RenderModel` (app) holds `ChapterRenderStatus` per chapter. `.ready(fileURL:duration:)` gives the `.m4a` in the
  output folder. Chapter ids are stable (name-based UUIDs from `RenderModel.chapterID`).
- `RenderQueue.prioritize(bookID:chapterID:)` and `RenderModel.renderNext(...)` already move a chapter to the front.
- `Books/<id>/timings/<chapterID>.json` holds `ChapterTimings`: chapter-wide sentence index → start second.
- `MenuBarPopover.swift` is a placeholder with disabled buttons. `AudioAppMain` already has a `MenuBarExtra` (window
  style), so the app keeps running when the library window closes.
- The app's book type is `AppBook`, which has no position fields. Core `Book.chapterID/sentenceIndex` is unused, so
  position needs its own store (below).

## Approach in one paragraph

A new core folder `Sources/AudiobookCore/Playback/` holds everything that can be tested without UI:
**PositionMapper** (pure: seconds ↔ chapter + sentence + offset, from `ChapterTimings`), **PositionStore** (one
small JSON file per book), **SleepTimer** (pure state machine) and **PlaybackEngine** (an `@MainActor` wrapper around
one `AVPlayer`: load a chapter file, seek, rate with pitch correction, skip, report time and chapter end). The app
adds **PlayerModel** (`@MainActor @Observable`). It owns the engine, picks the next chapter, saves the position,
asks `RenderModel` to render a chapter that is not ready and starts it when it becomes ready, and drives the sleep
timer. **NowPlayingController** mirrors PlayerModel into `MPNowPlayingInfoCenter` and routes
`MPRemoteCommandCenter` commands back to it. The player window and the menu bar popover are views over PlayerModel.

```
Chapters tab / Library ── Play ──► PlayerModel (@MainActor) ◄── NowPlayingController ◄── media keys, AirPods
     Player window ─────────────►     │   ▲                         (MPRemoteCommandCenter)
     Menu bar popover ──────────►     │   │ time, ended
                                      ▼   │
                              PlaybackEngine (AVPlayer) ── plays <Output>/<Book>/NN - <Chapter>.m4a
                                      │
     RenderModel.status / renderNext ◄┤ chapter not ready → prioritize, wait for .ready
     PositionMapper + timings/<ch>.json ─► PositionStore: Books/<id>/position.json (every 5 s, pause, quit)
```

## Shared contract (fixed)

Task 0 is done: the stubs below are written, the app builds without warnings, and the existing 448 tests pass. The
files themselves are the spec (signatures + doc comments); this is a summary. **Nobody changes a public signature or
shared type.** If one truly has to change, stop and report it instead.

`Sources/AudiobookCore/Playback/` (core):

- `PlaybackModels.swift` (complete, not a stub):
  - `PlaybackPosition`: `chapterID`, `sentenceIndex`, `secondsIntoSentence`, `savedAt`.
  - `BookPlaybackState`: `bookID`, `position?`, `speed`, `finishedChapterIDs`, `isFinished`.
  - `PlaybackSpeed`: `range` 1.0...2.5, `default`, `steps`, `clamp(_:)`, `label(_:)` ("1.25×").
  - `SleepTimerSetting`: `.off`, `.endOfChapter`, `.minutes(Int)`, `offeredMinutes` [15, 30, 60].
- `PositionMapper.swift`: `position(at:timings:savedAt:)`, `seconds(for:timings:)`,
  `loadTimings(booksDirectory:bookID:chapterID:)`.
- `PositionStore.swift`: `actor PositionStore(booksDirectory:)` with `load(bookID:)`, `save(_:) throws` and
  `remove(bookID:)`, saving to `Books/<id>/position.json`.
- `SleepTimer.swift`: `struct SleepTimer` with `setting`, `start(_:now:)`, `cancel()`, `remaining(now:)`,
  `shouldStop(now:)` and `shouldStopAtChapterEnd`. It keeps no clock; the caller ticks it.
- `PlaybackEngine.swift`: `@MainActor final class PlaybackEngine` and `PlaybackError`.
  - Properties: `rate`, `volume`, `isPlaying`, `currentTime`, `duration`, `fileURL`.
  - Methods: `load(fileURL:startAt:) async throws`, `play()`, `pause()`, `seek(to:) async`, `skip(by:) async`,
    `unload()`.
  - Callbacks: `onTime`, `onEnded`, `onFailed`.

`Sources/AudioApp/PlayerModel.swift` (app surface; bodies empty):

- `PlayerChapter`: `id`, `title`, `number`, `status`, `duration`, `isFinished`.
- `@MainActor @Observable final class PlayerModel`, state:
  - Current book: `currentBookID`, `currentChapterID`, `bookTitle`, `author`, `chapterTitle`, `cover`, `chapters`.
  - Playback: `isPlaying`, `isWaitingForRender`, `waitingProgress`, `elapsed`, `duration`, `speed`, `sleep`,
    `sleepRemaining`, `errorMessage`.
  - Resume: `lastBookID`, `lastBookTitle`, `hasBook`, `currentChapterNumber`.
- Setup: `init()`, `attach(render:library:)`, `bookRemoved(_:) async`.
- Actions: `play(bookID:chapterID:)`, `resume(bookID:)`, `togglePlayPause()`, `pause()`, `skipBack()`,
  `skipForward()`, `previousChapter()`, `nextChapter()`, `scrub(to:)`, `setSpeed(_:)`, `setSleep(_:)`; plus
  `skipBackSeconds` (15) and `skipForwardSeconds` (30).

Wiring done in task 0:

- `AudioAppMain` creates `PlayerModel` as `@State` and injects it into the library window and the `MenuBarExtra`.
  The popover also gets `LibraryModel` and `RenderModel`.
- `RootView.task` calls `player.attach(render:library:)`.
- `library.onBookRemoved` now calls `player.bookRemoved` and then `render.bookRemoved`.

## Tasks and models

Models are assigned by how hard the work is to get right, not by size:

- **Opus**: concurrency and AVFoundation edge cases, where a subtle bug only shows up after hours of listening.
- **Sonnet**: well-specified work against a fixed API (SwiftUI wiring, a documented framework, pure logic with clear
  rules).
- **Haiku**: short, factual, mechanical edits.

| # | Task | Model | Why that model | Owns (only these files) |
|---|---|---|---|---|
| 0 | Contract stubs ✅ done | Opus (lead session) | Sets the API everyone builds on; mistakes here cost every task | `Sources/AudiobookCore/Playback/*` (stubs), `Sources/AudioApp/PlayerModel.swift` (stub surface), wiring in `AudioAppMain.swift`, `RootView.swift` |
| 1 | Position + sleep logic: `PositionMapper`, `PositionStore`, `SleepTimer` | Sonnet | Pure logic with exact rules and table tests; little ambiguity | `Playback/PositionMapper.swift`, `Playback/PositionStore.swift`, `Playback/SleepTimer.swift`, their tests |
| 2 | Engine: `PlaybackEngine` | Opus | AVPlayer under Swift 6 isolation, time observers, end detection, rate above 2.0 with pitch, file replaced while loaded | `Playback/PlaybackEngine.swift`, `Tests/AudiobookCoreTests/PlaybackEngineTests.swift` |
| 3 | App brain: `PlayerModel` | Opus | Joins engine, render queue, position and sleep timer: waiting for a render, chapter advance, save timing and quit, races between them | `Sources/AudioApp/PlayerModel.swift` (bodies + private members), read-only helpers added to `RenderModel.swift` |
| 4 | Player window + menu bar popover + Play entry points | Sonnet | SwiftUI against the fixed PlayerModel surface, in the existing beige design | new `PlayerView.swift`, `MenuBarPopover.swift`, `AudioAppMain.swift` (window scene), Play buttons in `ChaptersTab.swift`, `LibraryView.swift`, `BookDetailView.swift` |
| 5 | Now Playing + media keys + AirPods | Sonnet | A documented MediaPlayer API; quirks are known and listed below | new `Sources/AudioApp/NowPlayingController.swift`, one line in `AudioAppMain.swift` to create it |
| 6 | Docs: `DESIGN.md` Phase 4 results, README status | Haiku | Short factual edits from a given summary | `docs/DESIGN.md`, `README.md` |
| 7 | Merge, build, end-to-end check | Opus (lead session) | Integration review across all tasks | n/a |

**Order:** task 0 first. Tasks 1–5 then run at the same time against the stubs. Tasks 3–5 code against the
PlayerModel *surface* and task 3 fills it in, so 4 and 5 build with the stub. Task 7 merges and checks, then task 6
writes the docs. The "done when" test is yours: several days of real listening.

### Rules for every task

Same as Phase 3:

- Work in your own copy of the repo
  (`rsync -a --exclude .build --exclude build <repo>/ <ws>/`) and build and
  test there (`swift build`, `scripts/test.sh`).
- When green, copy back only the files you own.
- Swift 6, macOS 26, Command Line Tools only (no Xcode).
- Swift Testing for tests. Doc comments on public API. No force unwraps outside tests.
- Keep the beige design (`Theme.swift`: `PillButtonStyle`, `.card()`, `Chip`).
- Report: files changed, test counts, anything left undone, any contract problem.

### Task 1: Position and sleep logic (Sonnet)

- `PositionMapper` as specified, with table tests: before the first sentence, exactly on a start, between sentences,
  after the last, past `duration`, empty timings, unknown sentence index, and a round trip (seconds → position →
  seconds within 0.01 s).
- Voice-change test: the same position mapped through two different `ChapterTimings` for the same chapter lands on
  the same sentence.
- `PositionStore`: round trip, missing file → nil, corrupt file → nil (no throw), atomic write, `remove`.
- `SleepTimer`: off never stops; minutes stop at the deadline (inject `now`); end-of-chapter sets the flag and
  never stops by time; changing the setting restarts it.

### Task 2: Playback engine (Opus)

- One `AVPlayer`; load replaces its item. Wait for `.readyToPlay` (`AVPlayerItem.status`, async) and seek to
  `startAt` with zero tolerance *before* first play, so resume does not jump.
- Rate: set `audioTimePitchAlgorithm = .timeDomain` on every item. If `.timeDomain` sounds wrong above 2.0×, try
  `.spectral` and note the result. `play()` uses `player.rate = rate` (`defaultRate` too), not `play()`, so the
  speed sticks.
- `onTime`: `addPeriodicTimeObserver` every 0.25 s on the main queue. Remove it on deinit and when the item is
  replaced. Keep the closure `@Sendable` and hop to `MainActor` explicitly, so Swift 6 does not trap.
- `onEnded`: `AVPlayerItem.didPlayToEndTimeNotification` for the current item only (a late notification from a
  replaced item must be ignored). `onFailed`: item status `.failed` and `failedToPlayToEndTime`.
- `skip(by:)` clamps to 0…duration; skipping past the end calls `onEnded` once.
- The output file can be replaced atomically by a re-render while loaded. The current item keeps playing (the old
  inode stays open), and reloading at the same seconds is the caller's job. Document this.
- Tests (generate a short AAC `.m4a` with `AudioEncoder` from a sine CAF, as `AudioEncoderTests` does): load and
  start-at lands within 0.05 s; rate 2.5 keeps `rate` after pause/play; end fires exactly once; skip clamps; loading
  a missing file calls `onFailed`/throws. Mark tests that need audio output `.enabled(if:)` if CLI playback
  turns out to be flaky.

### Task 3: PlayerModel (Opus)

- Creation and wiring are done (task 0). `attach(render:library:)` stores the models, creates the
  `PlaybackEngine` and a `PositionStore(booksDirectory: AppLibraryStore().booksDirectory)`, and loads
  `lastBookID`. It is idempotent, because `RootView.task` runs again when the window reopens.
- **Chapter list** for the current book: the included chapters of its saved render plan, in order (ids from
  `RenderModel.chapterID`). Status comes from `RenderModel.status(of:in:)`.
- **Play a chapter:**
  - If it is `.ready`, load its file at the mapped position (`PositionMapper.seconds`, or 0 for a fresh chapter)
    and play.
  - Otherwise, set `isWaitingForRender = true`, call `RenderModel.renderNext`, and when the status becomes `.ready`
    (observe RenderModel), load and play if the user has not picked something else meanwhile.
  - If it is `.failed`, show the message and do not play.
- **Chapter end:**
  - If the sleep setting is end-of-chapter, stop there and save the position at the start of the next chapter.
  - Otherwise, mark the chapter finished and go to the next included chapter (waiting for its render as above).
  - After the last chapter, stop and save the position as "finished".
- **Previous chapter:** if more than 3 s into the chapter, go back to its start, else to the previous chapter.
- **Position saving:**
  - Save every 5 s while playing, on pause, on chapter change, on book change, and on
    `NSApplication.willTerminateNotification`.
  - Saved as `PlaybackPosition` via `PositionMapper` from the chapter's timings. Without timings, save sentence 0 +
    raw seconds and note it.
  - Store "last played book" in `UserDefaults`, so the menu bar can resume after a relaunch without playing
    automatically.
- **Speed** is saved per book in `BookPlaybackState`. The default for new books is 1.0.
- **Sleep timer:** tick from `onTime`. At 0, fade the volume over the last 5 s, then pause and save. The setting
  resets to off after it fires.
- **Removing a book** (`bookRemoved`, already hooked up): stop if it is playing, clear `lastBookID` if it matches,
  and `PositionStore.remove`.
- **A ready chapter re-rendered while it plays** (new `.ready` event for the current chapter): reload at the same
  *sentence* position, mapped through the new timings.
- Tests: none automated (app target). Build cleanly, then run the manual checklist in task 7.

### Task 4: Player window and menu bar (Sonnet)

- **Player window:** a new `Window("Player", id: "player")` scene in `AudioAppMain`, about 420×640, resizable,
  with the same `.environment(...)` models as the library window.
  - Top: cover, book title, author.
  - Middle: chapter title, scrubber (elapsed / remaining, drag to `scrub(to:)` on release only), and the transport
    row: previous chapter, back 15, play/pause (large), forward 30, next chapter.
  - Bottom: a speed menu (`PlaybackSpeed.steps`, shown as "1.25×") and a sleep menu (Off, End of chapter, 15, 30,
    60 min; shows time left when on).
  - Below: the chapter list with the current chapter highlighted, the render state per row (as in the Chapters tab),
    and a click to play.
  - While waiting for a render, show "Preparing chapter…" with the chapter's progress.
- **Menu bar popover** (replace the placeholder), about 300 pt wide:
  - Small cover, book, chapter, a progress bar for the chapter, back 15 / play-pause / forward 30, and the speed as a
    compact menu.
  - Buttons: "Open Player" (`openWindow(id: "player")`), "Open Library", and Quit.
  - With nothing loaded: "Resume <last book>" when one exists, else "Nothing playing".
- **Play entry points:**
  - A Play pill on the book detail header: resume, or start at the first included chapter.
  - "Play from Here" in the Chapters tab row context menu, next to "Render Next".
  - Play on a library card's context menu.
- **Keyboard** in the player window: space = play/pause, ← / → = back 15 / forward 30, ⌘← / ⌘→ = previous / next
  chapter.
- Closing the player window does not stop playback.

### Task 5: Now Playing and remote commands (Sonnet)

- `@MainActor final class NowPlayingController`, created with the PlayerModel and observing it
  (`withObservationTracking`, re-armed on each change).
- `MPNowPlayingInfoCenter.default().nowPlayingInfo`:
  - Fields: title = chapter, album = book, artist = author, artwork (`MPMediaItemArtwork` from the cover), duration,
    elapsed, `playbackRate` = speed when playing else 0, and `defaultPlaybackRate` = 1.
  - Set `playbackState` too: on macOS this decides whether media keys go to the app.
  - Update elapsed on play/pause/seek/chapter change only, not on every tick. The system extrapolates from rate.
- `MPRemoteCommandCenter`: play, pause, togglePlayPause, skipBackward (15) / skipForward (30) with
  `preferredIntervals`, previousTrack / nextTrack = chapters, changePlaybackPosition = scrub,
  changePlaybackRate with `supportedPlaybackRates` = steps. Disable the commands that do not apply (no book loaded).
- Handlers may be called off the main thread. Make them `@Sendable` and hop with `Task { @MainActor in … }`,
  returning `.success` at once.
- AirPods: removing an AirPod should pause through the system's pause command. Verify it by hand. macOS has no
  `AVAudioSession` route-change notification, so if it doesn't pause, note it in the report rather than working
  around it.
- Manual check list in the report: F8 / media keys, Control Center Now Playing shows cover and scrubber, AirPods
  double-tap = next/skip as the system maps it.

### Task 6: Docs (Haiku)

After task 7: tick the finished Phase 4 items in `DESIGN.md`, add a short "Phase 4 results" paragraph with the facts
given, and update the README status line to "Phase 4 done … Phase 5 (voice + polish) is next".

### Task 7: Merge and check (Opus, lead session)

Merge tasks 1–5, `swift build` with no new warnings, `scripts/test.sh`, then run `scripts/run.sh` and go through:

- Play a ready chapter, pause, quit, and relaunch: "Resume" lands on the same sentence.
- Play a chapter that is not rendered: it jumps the queue, shows "Preparing…", then starts by itself.
- The chapter end advances, and end-of-chapter sleep stops instead. A 15-minute timer, set to a short test value
  in a debug build, fades and pauses.
- 2.5× speed sounds pitch-correct and survives pause/play and a chapter change.
- Close all windows: playback continues and the menu bar controls work. Media keys and Control Center work.
- Remove the playing book: playback stops and nothing crashes.

### Task 7 results (Dec 6, 2026)

Build: no warnings. Tests: 481 in 38 suites pass (two full runs).

Checked in the running app (built with `scripts/build-app.sh`), with *Courage Is Calling* (72 chapters, all rendered)
and *The Psychology of Money* (not rendered):

| Check | Result |
|---|---|
| Play from the book page | Pass: the Player window opens and plays chapter 1 |
| Skip forward 30 s, pause | Pass: paused at 1:06, saved as sentence 12 + 2.3 s |
| Quit, relaunch, Play | Pass: resumed at 1:07, same sentence |
| Chapter end | Pass: chapter 3 got a ✓ and chapter 4 started by itself |
| Previous / Next | Pass: Previous restarts after 3 s, else goes back; Next goes forward |
| Unrendered book | Pass: "Preparing chapter… 0%", then playback started by itself about 15 s later |
| Stop render while playing | Pass: render stopped and the finished chapter was kept |
| App log | Pass: no errors or faults |

Not checked yet (need a person at the keyboard):

- Speed menu (2.5× pitch, speed held across pause and chapter change) and the sleep timer menu. Pop-up menus can't
  be driven in the background.
- Menu bar popover with the library window closed, media keys, Control Center Now Playing, AirPods.
- Removing the playing book (skipped, to keep the user's library intact).

#### Errors found

1. **Swapped accessibility labels.** In `PlayerView.swift`, VoiceOver reads the Previous chapter button
   (`backward.end.fill`) as "Go To End" and the Next chapter button (`forward.end.fill`) as "Go To Start". These
   are the icons' default names. Fix: add `.accessibilityLabel("Previous chapter")` and
   `.accessibilityLabel("Next chapter")`.
2. **Saved position moves after pausing.** Paused at sentence 12 + 2.33 s; the save on quit, still paused, wrote
   sentence 12 + 3.07 s. Resume lands within a second, so it's minor, but a paused player should save the same
   position every time. The likely cause is the engine's `currentTime` at pause time lagging behind the real stop
   point, or the player rendering a little past the pause before it stops. Check `PlayerModel.pause()` and
   `currentPosition()`.

## Risks

- **Media keys from an ad-hoc-signed app:** Now Playing needs a real bundle (we have one via `build-app.sh`).
  Another app playing audio can still grab the keys until we play once. Accept this.
- **Rates above 2.0×:** `.timeDomain` is meant for speech but may sound metallic near 2.5×. Task 2 compares it with
  `.spectral`.
- **Chapters without timings** (rendered before timings existed, or failed to write): position falls back to raw
  seconds, so it does not survive a voice change for those chapters. That only matters once Phase 5 adds voice
  changes.
- **Chapter id changes:** ids come from detected ranges. Editing chapters later (Phase 5 review edits) changes ids
  and orphans a saved position. The fallback is to start at the first included chapter. Note it for Phase 5.
- **Gapless chapter changes:** loading the next file takes a moment, which is fine between chapters.
  `AVQueuePlayer` preloading is a possible later polish, not needed for the MVP.
