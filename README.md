# AudioApp

A native macOS app that turns text PDFs into per-chapter audiobooks (one M4A per chapter), with a built-in player and a menu bar icon.

Status: Phase 3 done: imports PDFs, detects and cleans chapters, and renders each included chapter to an M4A in your audiobook folder. The player (Phase 4) is next.

## Requirements

- macOS 26 or later, Apple Silicon
- Swift 6.2+ toolchain (Command Line Tools are enough; Xcode is optional)

## Build and run

```sh
scripts/build-app.sh          # release build -> build/AudioApp.app (ad-hoc signed, sandboxed)
scripts/build-app.sh --debug  # debug build
scripts/run.sh                # build and open
scripts/test.sh                # run unit tests (plain `swift test` works with Xcode; see script for CLT-only flags)
scripts/make-icons.sh          # regenerate Resources/AppIcon.icns from Sources/AudioApp/LogoArt.swift
```

You can also open `Package.swift` in Xcode.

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

MIT
