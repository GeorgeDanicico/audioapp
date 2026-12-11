# AudioApp

A native macOS app that turns text PDFs into per-chapter audiobooks (one M4A per chapter), with a built-in player and a menu bar icon. Books are read by natural [Kokoro](#voices) voices that run on your Mac, or by the Apple system voices.

Status: Phase 3 done: imports PDFs, detects and cleans chapters, and renders each included chapter to an M4A in your audiobook folder. The player (Phase 4) is next.

## Requirements

- macOS 26 or later, Apple Silicon
- Swift 6.2+ toolchain (Command Line Tools are enough; Xcode is optional)
- For the Kokoro voices: about 1 GB of free disk space, and an internet connection for the one-time model download

## Build and run

```sh
scripts/build-app.sh          # release build -> build/AudioApp.app (ad-hoc signed, sandboxed)
scripts/build-app.sh --debug  # debug build
scripts/run.sh                # build and open
scripts/test.sh                # run unit tests (plain `swift test` works with Xcode; see script for CLT-only flags)
scripts/make-icons.sh          # regenerate Resources/AppIcon.icns from Sources/AudioApp/LogoArt.swift
```

You can also open `Package.swift` in Xcode.

## Voices

AudioApp has two speech engines. You choose a voice in Settings, and each audiobook keeps the voice it was created with.

| | Kokoro voices (default) | Apple voices |
|---|---|---|
| Engine | [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), an open text-to-speech model with 82 million parameters | `AVSpeechSynthesizer`, built into macOS |
| Voices | 15 English voices, American and British; the default is Heart | The voices installed on your Mac |
| Setup | One-time download of about 1 GB | None |
| Speed setting | Yes | Yes |
| Pitch setting | No | Yes |

### How Kokoro is used

- **Model:** the app uses the [Core ML version of Kokoro-82M](https://huggingface.co/FluidInference/kokoro-82m-coreml), run through the [FluidAudio](https://github.com/FluidInference/FluidAudio) Swift package.
- **Download:** the model comes from Hugging Face the first time a Kokoro voice is needed, or when you click Download in Settings. Settings also shows its size and can delete it.
- **Privacy:** speech is generated on your Mac. The text of your books is not sent to a speech service.
- **Voice choice:** the app offers the English voices graded C or higher on the [Kokoro voice card](https://huggingface.co/hexgrad/Kokoro-82M/blob/main/VOICES.md).
- **Rendering:** Kokoro speaks one sentence at a time, which gives the player exact sentence start times.

The code is in `Sources/AudiobookCore/Speech/`: `KokoroEngine` downloads and loads the model, `KokoroRenderer` speaks with it, `KokoroVoices` lists the voices, and `VoiceRouter` picks the engine for each paragraph.

## Layout

- `Sources/AudiobookCore/` - UI-free library: `PDFIngest`, `ChapterDetection`, `TextCleaning`, `Speech`, `Encoding`, `RenderQueue`, `Library` (models and `LibraryStore`)
- `docs/` - design doc and per-milestone plans (`DESIGN.md`, `PHASE-3-PLAN.md`)
- `Sources/AudioApp/` - SwiftUI app (library, chapters, rendering progress, storage and voice settings, menu bar extra)
- `Tests/AudiobookCoreTests/` - Swift Testing tests
- `Resources/` - `Info.plist`, entitlements
- `scripts/` - bundle/sign/run scripts

## Persistence note

SwiftData's `@Model` macro plugin is not shipped with Command Line Tools, so models are Codable structs persisted as JSON via `LibraryStore`. With full Xcode these can move to SwiftData.

## License

MIT for AudioApp's own code. The Kokoro-82M model and its Core ML version are Apache-2.0.

FluidAudio also bundles a LuxTTS lexicon generated from eSpeak NG (GPL-3.0). Kokoro does not use it, but the build copies it into the app bundle, so check its terms before you distribute a build.
