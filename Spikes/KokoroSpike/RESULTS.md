# Spike: Kokoro-82M as a second voice engine

Run on 2026-12-10. Apple M5, 32 GB, macOS 27.2, Command Line Tools only (no Xcode), Swift 6.3.3. Kokoro through [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.6 (`KokoroAneManager`, ANE v3 pipeline, Core ML).

## Verdict: GO, pending a listening check

Kokoro renders a book on this Mac about **19–30× faster than real time** once the models are compiled. It returns plain 24 kHz Float32 samples that fit the app's CAF cache and AAC encoder as they are. Rendering **one sentence per call gives exact sentence start times** with no word markers needed. Memory stays flat at about 1 GB over a 25-minute render. It builds with Command Line Tools only, because Core ML needs no Metal toolchain.

Whether it sounds better than Ava or Jamie (Premium) is for you to judge: **open `output/index.html`** (see "How to listen").

## What the spike does

`Sources/KokoroSpike/KokoroSpike.swift`:
- `render` reads the same Meditations sample as `SpeechSpike` (502 words, archaic English) or `--sample modern`. That is a short scene written for this spike, with dialogue, `$1,250`, `7:45`, `14 March 2023`, `Dr.`, `St. Ives` and `3.5 km`.
- It splits paragraphs into sentences: NLTokenizer plus the app's abbreviation guard.
- Each sentence goes through `synthesizeDetailed`; near-silence at the ends is trimmed, and a 0.25 s gap goes between sentences. Silences after headings (0.8 s) and paragraphs (0.4 s) match the app.
- Audio is written as AAC `.m4a` at 64 kbps, as in the app, but at Kokoro's native 24 kHz.
- Each sentence's start time goes to `output/<name>.timings.json`.
- `--mode paragraph` sends a whole paragraph per call instead, with sentence times estimated by character position.
- `apple` renders the same text with a system voice through `say`, for comparison.
- `normalize` prints, per sentence, the text Kokoro will actually say and its phonemes.
- `page` writes `output/index.html`, with every clip, its render time and its speed.

## Numbers

Release build, models already compiled. "Speed" = seconds of audio ÷ seconds of wall time (synthesis + AAC encoding).

| Run | Voice | Audio | Wall | Speed |
|---|---|---|---|---|
| Meditations, per sentence | af_heart | 151.9 s | 8.08 s | **19×** |
| Meditations, per sentence | bf_emma / bm_george / af_bella / am_michael | 142–166 s | 7.3–9.1 s | 18–20× |
| Meditations, per paragraph | af_heart | 153.7 s | 7.68 s | 20× |
| Meditations, legacy pipeline | af_heart | 152.3 s | 9.19 s | 17× |
| Modern, per sentence | af_heart / bf_emma / bm_george / am_michael | 43–51 s | 1.3–1.8 s | **28–34×** |
| Modern, per paragraph | af_heart | 44.6 s | 1.47 s | 30× |
| **Stress: Meditations ×10** (5,002 words) | af_heart | **1,509.9 s (25 min)** | 78.3 s | **19×** |
| Reference: `say` | Ava (Premium) / Jamie (Premium) / Evan (Enhanced) | 139–157 s | 2.2–2.9 s | 55–65× |

- **Books:** at 19×, a 10-hour book renders in about 30 minutes. That is slower than `say` (55–65×), and faster than the app's own Phase 3 run with Ava Premium (about 10×, at the paragraph level, with its overhead).
- **Long sentences cost more.** Meditations has 30–60-word sentences. Those go past the largest static decoder bucket (240 frames, 6 s of audio) onto the slower general chain (about 1.6 s per call). Modern prose, with sentences under 6 s, stays on the fast all-Neural-Engine path at about 30×.
- **Memory:** peak footprint 0.88–1.09 GB (`/usr/bin/time -l`), the same at 2.5 minutes and at 25 minutes. Maximum RSS shows about 2 GB because of mapped model files.
- **Determinism:** each voice gave the same audio length on every repeat run.

## First-run costs

| Cost | Size or time | Where |
|---|---|---|
| Model download (Hugging Face `FluidInference/kokoro-82m-coreml`, pinned release) | **1.4 GB** | `~/.cache/fluidaudio/Models/kokoro-82m-coreml` |
| Neural Engine compile cache | **1.5 GB** | `~/Library/Caches/<process name>` |
| First `initialize()` (download + compile) | 45 s, plus about 10 s on the first synthesis | once per machine |
| First use of each decoder size | about 10 s, once (seen as one 10–12 s call) | once per machine and executable |
| Warm `initialize()` | 0.3–1.5 s | every launch |

The app should treat the engine as an optional download of about 3 GB on disk, warmed in the background. One option is `initialize(prewarm: .stages)`, which compiles every bucket up front (about 37 s once) so no chapter stalls.

## Sentence timings

- **Per sentence (recommended):** the start time is wherever the sink is when the sentence is written, so it is exact by construction. `timings.json` is monotonic, and the last start comes before the duration. The joined sentences show no clicks in the files, but listen for whether the 0.25 s gaps sound natural (`--sentence-gap` changes it).
- **Per paragraph:** Kokoro packs sentences itself and may sound more connected. Sentence times are only estimated here. `KokoroAneSynthesisResult.predictedDurations` gives frame counts per phoneme token, which could time sentences exactly, but this spike does not do that.

## Text handling

Kokoro's English frontend uses the Misaki lexicon, with a BART G2P fallback and a text normalizer. **It does not use eSpeak.**

- **Read correctly:** "Chapter three", "doctor Ellis", "seven forty five", "nine ten", "one thousand two hundred and fifty dollars", "the fourteenth of march twenty twenty three", "three point five kilometers".
- **Archaic English is fine:** thou, hast, dost, wilt, seest, doest, thyself.
- **Wrong:** "St. Ives" is spoken as "stat Ives" (`stˈæt.`). Fix it with `setEnglishCustomLexicon`, or expand "St." → "Saint" in `SpeechTextShaper` before synthesis.
- NLTokenizer splits after "St.", which would cut a sentence in two. The app's `SentenceSplitter` already guards against this, and the spike copies that guard.

## License check

- **Kokoro-82M weights:** Apache 2.0. **FluidAudio code:** Apache 2.0. Both fit the app's MIT license.
- **Catch:** FluidAudio has a single library product, and it always links `LuxTtsG2pResources`, a lexicon for a different model (LuxTTS). That lexicon is generated from eSpeak NG, which is **GPL-3.0** (`ThirdPartyLicenses/LuxTtsEnglishG2P-LICENSE.md`). Kokoro never reads it, but it would be in the app bundle.
  - For a personal build this does not matter.
  - Before distributing builds, either ask upstream for a separate Kokoro-only product, vendor only the `KokoroAne` sources, or check whether `Package@swift-6.2.swift` exposes a trait that drops it.

## Fit with the app

- **Integration point:** `KokoroRenderer: ParagraphSynthesizing`, next to `SpeechRenderer`, with voice IDs such as `kokoro:af_heart`.
- **Input:** it renders each `CleanedParagraph.sentences` entry separately, so the app's splitter and shaper stay the single source of truth.
- **Output:**
  - The renderer writes the same 16-bit CAF cache.
  - Either set `sampleRate` to 24,000 for Kokoro books, or resample to 22,050 with the existing `AVAudioConverter` path.
  - It returns the exact `SentenceTiming`s.
- **Serialisation:** `KokoroAneManager` is an actor, and the queue already renders one paragraph at a time.
- **Voices:** 28 English voices. The prefix gives accent and gender: `af_` American female, `am_` American male, `bf_` British female, `bm_` British male. The best-regarded are `af_heart`, `af_bella`, `bf_emma` and `bm_george`.
- **Speed control:** the `speed` parameter (default 1.0) maps to the app's speech rate setting.

## How to listen

```bash
open Spikes/KokoroSpike/output/index.html
```

Clips are not committed (`Spikes/*/output/` is git-ignored). To make them again:

```bash
cd Spikes/KokoroSpike
swift build -c release
.build/release/KokoroSpike render --voice af_heart,af_bella,am_michael,bf_emma,bm_george
.build/release/KokoroSpike render --voice af_heart,bf_emma,bm_george,am_michael --sample modern
.build/release/KokoroSpike render --voice af_heart --mode paragraph
.build/release/KokoroSpike apple --voice "Ava (Premium)"
.build/release/KokoroSpike apple --voice "Ava (Premium)" --sample modern
.build/release/KokoroSpike page
```

To try your own text, put paragraphs separated by blank lines in a file and run `render --text-file chapter.txt`, then `page`.

## Open questions for the listening check

1. Kokoro or Ava/Jamie Premium: which would you rather hear for 10 hours?
2. Per sentence or per paragraph (`af_heart`): do the 0.25 s sentence gaps sound natural, or choppy?
3. Which voices are worth offering?
