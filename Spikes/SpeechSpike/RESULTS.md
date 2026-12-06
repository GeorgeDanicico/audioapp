# Phase 0 spike: speech-to-M4A with AVSpeechSynthesizer

Run on 2026-12-05. macOS 27.2.1 (26B131), Apple Silicon, Command Line Tools only, Swift 6.3.3 (Swift 6 language mode).

## Verdict: GO

`AVSpeechSynthesizer.write(_:toBufferCallback:toMarkerCallback:)` → `AVAudioConverter` → `AVAudioFile` (AAC) works from a plain CLI. It is fast (roughly 75–190x real time), deterministic, and stable over a 5,000-word / 26-minute render. Peak memory stays flat at about 53 MB. Sentence timings match the audio to the sample: every timed sentence start falls right after a silent gap in the decoded M4A.

There are two traps, and a naive implementation hits both (see Quirks 1 and 2):

1. **A zero-length buffer does NOT mean the utterance is finished.** Treat it that way and you silently lose about two-thirds of the audio.
2. **`byteSampleOffset` is in bytes and restarts at 0 for each internal chunk.** It is not counted in frames from the start of the utterance.

Both have simple, verified workarounds, which are built into the spike.

## What the spike does

`Sources/SpeechSpike/SpeechSpike.swift`:
- `voices` lists the English voices: name, identifier, language, quality, Personal-Voice and novelty flags, and the best default.
- `render` takes the default sample (Meditations Book II, George Long translation: a heading plus 4 paragraphs, 502 words). It renders one utterance per paragraph, one after another, on a single reused `AVSpeechSynthesizer`. It adds a per-paragraph watchdog, converts the audio to one canonical PCM format, and inserts silence (0.8 s after the heading, 0.4 s between paragraphs). It streams the AAC into a temp `.m4a`, adds metadata with a passthrough export, and moves the file into `output/<name>.m4a`. It also writes `output/<name>.timings.json` (`[{index, text, startSeconds}]`) and, for comparison, `output/<name>.timings.sentence-markers.json` (the engine's raw sentence markers).
- `inspect <file>` prints the duration and metadata as AVFoundation reads them.

## Voices found on this machine

180 voices in total, 41 English. **There are no Enhanced or Premium voices installed. Every English voice is `default` quality.** Personal Voice authorization is `denied` (1). A CLI cannot show the prompt, so no Personal Voices are listed.

| Family | Identifier prefix | Examples | Buffer format |
|---|---|---|---|
| Modern Apple TTS (compact / super-compact) | `com.apple.voice.(super-)compact.*` | Samantha (en-US), Daniel (en-GB), Karen (en-AU), Moira (en-IE), Rishi (en-IN), Tessa (en-ZA) | 22050 Hz, 1 ch, Float32, non-interleaved |
| Eloquence | `com.apple.eloquence.*` | Eddy, Flo, Reed, Rocko, Sandy, Shelley, Grandma, Grandpa (en-US and en-GB) | **16000 Hz**, 1 ch, Float32, non-interleaved |
| Legacy MacinTalk | `com.apple.speech.synthesis.voice.*` | Fred, Kathy, Ralph, Junior, Albert + novelty voices (Zarvox, Bells, ...) | 22050 Hz, 1 ch, Float32, non-interleaved |

Best-default ranking: quality (premium > enhanced > default), then engine family (modern > Eloquence > MacinTalk), then en-US, then name. Novelty and Personal voices are skipped. Result: **Samantha (`com.apple.voice.compact.en-US.Samantha`)**.

## Numbers

Release build. RTF = audio seconds / wall seconds for synthesis + encoding. The metadata export adds about 0.01–0.05 s.

| Run | Voice | Words | Audio | Wall | RTF | Size | Bytes/hour | Actual bitrate | Peak RSS (`time -l`) |
|---|---|---|---|---|---|---|---|---|---|
| sample (best) | Samantha compact en-US | 502 | 142.66 s | 1.72 s | **83x** | 1.17 MB | **29.5 MB/h** | 64.8 kbps | ~52 MB |
| sample | Eddy (Eloquence, 16 kHz, resampled) | 502 | 160.13 s | 0.95 s | 168x | 1.08 MB | 24.3 MB/h | 53.1 kbps | 51.7 MB |
| sample | Fred (MacinTalk) | 502 | 167.89 s | 1.43 s | 117x | 1.36 MB | 29.1 MB/h | ~64 kbps | 51.3 MB |
| sample | Daniel super-compact en-GB | 502 | 151.41 s | 2.07 s | 73x | 1.24 MB | 29.5 MB/h | ~64 kbps | 51.6 MB |
| **stress** | Samantha | 5,002 | 1416.5 s (23.6 min) | 12.13 s | **117x** | 11.6 MB | 29.5 MB/h | 64.9 kbps | **52.9 MB** |
| **stress** | Eddy | 5,002 | 1588.4 s (26.5 min) | 8.31 s | 191x | 10.8 MB | 24.5 MB/h | 53.6 kbps | **53.3 MB** |

- The stress tests had 0 watchdog timeouts and 0 late buffers. Timings were monotonic, and the last sentence start (1410.3 s) came before the duration (1416.5 s). Per-paragraph audio length was identical on every repeat, so synthesis is deterministic.
- Memory does not grow with length because PCM is streamed straight into the AAC file and never accumulated.
- Speaking rate at the default `AVSpeechUtteranceDefaultSpeechRate` is about 180–210 wpm. At this rate a 100k-word book is about 8–9 h of audio, about 250 MB at 64 kbps, and about 5–7 min of render time with these voices.
- `afinfo output/sample.m4a`: `m4af`, 1 ch, 22050 Hz AAC, 142.664 s, bit rate 64800 bps, `3145751 valid frames + 2112 priming + 937 remainder`. Gapless info (`iTunSMPB`) is written, so the priming does not shift timings.
- The first run of the very first render shows RTF ≈ 1.5x on the 2-word heading. That is engine warm-up of about 0.3–0.5 s, a one-off cost per synthesizer.

**Caveat:** Premium and Enhanced (neural) voices were not available to test. They are expected to be much slower (single-digit RTF is plausible) and may deliver a different sample rate. The converter path that handles this is already exercised: Eddy's 16 kHz audio is resampled to 22.05 kHz with correct timings. **Re-run this spike after installing a Premium voice before fixing the production rate and performance budgets.**

## Encoding approach chosen

**`AVAudioFile(forWriting:settings:commonFormat:.pcmFormatFloat32, interleaved:false)`** with `kAudioFormatMPEG4AAC`, 22050 Hz, 1 ch, `AVEncoderBitRateKey = 64000`, and a `.m4a` extension, which gives the `m4af` container.
- Why: it takes PCM buffers directly, streams to disk, and writes a correct edit list and gapless info. It is about 20 lines of code. AVAssetWriter would need CMSampleBuffer wrapping and gives nothing extra for audio-only.
- Canonical PCM: Float32, mono, non-interleaved, 22050 Hz. All voices seen already deliver this format except Eloquence (16 kHz). Conversion uses one `AVAudioConverter` per utterance with the input-block API, flushed with `.endOfStream` at the utterance's `didFinish` so no resampler tail is lost. When the source format already equals the canonical format, the converter is skipped.
- Silence is a zeroed buffer of the canonical format, written between utterances.
- Bitrate: Apple's AAC encoder treats 64 kbps as a target, not CBR. Band-limited 16 kHz input (Eloquence) comes out around 53 kbps.
- **Metadata works.** After `AVAudioFile` is closed (`close()`, macOS 15+), an `AVAssetExportSession` with `AVAssetExportPresetPassthrough` and `export(to:as: .m4a)` sets `metadata` to `AVMutableMetadataItem`s. It takes about 10 ms with no re-encode, and duration and gapless info are preserved. Use **either** the `iTunesMetadata*` identifiers **or** the `common*` ones, not both. Setting both writes duplicate `©nam/©ART/©alb` atoms. The spike uses `iTunesMetadataSongName/Artist/Album`.
- Atomicity: the raw file and the export are written to hidden temp files in `output/`, on the same volume. The result is put in place with `FileManager.replaceItemAt` or `moveItem`, and the temps are removed.

## Sentence timing reliability

| Voice family | `.sentence` markers | `.word` markers |
|---|---|---|
| Modern (Samantha, Daniel) | Delivered, but **semantically unreliable** | Complete (169/170, 136/137: hyphenated words such as "co-operation" count as one) |
| Eloquence (Eddy) | **Never delivered** | Complete (a few extra) |
| MacinTalk (Fred) | **Never delivered** | Delivered, more than the word count (extra tokens, e.g. punctuation) |

Problems with the engine's sentence markers (modern voices):
- They split at internal chunk boundaries and some clause boundaries (`;`, mid-sentence), giving 4 extra "sentences" in the 502-word sample and 40 in the stress run.
- **Wrong text ranges.** In one paragraph the first sentence marker came back with `textRange {125,5}` (the word "loses") instead of the opening sentence, so the real first sentence had no marker at all.
- When a sentence marker and the first word marker of the same sentence both exist, their times agree exactly (max delta 0.000 s).

**Decision (the default in the spike, `--timing-source words`):** split sentences with `NLTokenizer(unit: .sentence)` and time each one by the first `.word` marker whose range starts inside it. This works for every voice family, matches the text the app will highlight, and was verified against the audio: RMS in the 150 ms before each timed start is about 0–10 (silence), and in the 300 ms after it is about 3000–7000 (speech). This held for Samantha and for the resampled Eddy. `--timing-source sentence` uses the engine markers instead and falls back per paragraph when there are none.

## Quirks, bugs hit and workarounds

1. **Zero-length buffers mark chunk ends, not utterance ends.** AVSpeechSynthesizer splits any utterance longer than about 1–2 sentences (about 120–250 characters) into internal chunks. Each chunk ends with a `frameLength == 0` buffer, and more audio follows. Every voice family behaves this way (12 chunks for the 5 sample utterances, 111 for the 41 stress utterances). With "zero-length = done", the first render produced **47 s instead of 143 s** and silently dropped the rest. **Fix: completion = `AVSpeechSynthesizerDelegate.speechSynthesizer(_:didFinish:)`, which does fire for `write()`.** It arrives on the main thread after the last buffer. Zero late buffers were seen over 46 utterances. Match the `AVSpeechUtterance` by identity. `didCancel` is treated as a failure.
2. **`byteSampleOffset` is in BYTES, relative to the current chunk.** For Float32 mono, divide by `mBytesPerFrame` (4). It restarts at 0 after every zero-length buffer, so absolute frame = (frames received before the last zero-length buffer) + byteSampleOffset / bytesPerFrame. Markers for a chunk arrive just after that chunk's first buffer, so the running counter is the correct base. This was verified against the audio.
3. **Run loop / actors.** Nothing special was needed. `@main struct ... static func main() async` runs on the main actor, and the `await withCheckedContinuation` frees the main queue. All buffer, marker and delegate callbacks arrived **on the main thread**. No explicit `RunLoop.run` was needed. Shared state lives in an `NSLock`-protected `@unchecked Sendable` collector, and the callback closures are created in a `nonisolated` function. As a precaution, this keeps Swift 6 from inferring them `@MainActor` and adding a runtime isolation check that would trap if Apple ever delivers on another queue. This trap was not observed, because delivery is on main.
4. **Swift 6 warnings:** `AVAudioConverterInputBlock` is `@Sendable`, so the "provided once" flag and input buffer go in a small `@unchecked Sendable` box.
5. **Voice identifiers change under you.** The first `voices` run listed `com.apple.voice.super-compact.en-US.Samantha`. After the first synthesis, the system had swapped in `com.apple.voice.compact.en-US.Samantha` (an asset upgrade in the background). Production must not assume a stored identifier still exists. Fall back by name + language, then to best-default.
6. **Watchdog:** `stopSpeaking(at: .immediate)` plus resuming the continuation works, and the same synthesizer renders the next utterance normally (verified with an artificially short timeout while ignoring completion). Late buffers from a cancelled utterance go to that utterance's own collector and are dropped and counted, so they never leak into the next paragraph.
7. First-utterance warm-up is about 0.3–0.5 s.
8. Personal Voice needs `requestPersonalVoiceAuthorization`. From a CLI the status is `denied`, so test it in the real app bundle with a usage description.

## Recommendations for production

**Speech module**
- One long-lived `AVSpeechSynthesizer` per render job, on the main actor (or a dedicated actor that hops to main). Send one utterance per paragraph, in sequence.
- Completion = delegate `didFinish` for the matching utterance. **Never** use the zero-length buffer for this. Keep a watchdog scaled to text length (for example `max(30 s, 0.5 s × words)` for slow neural voices) and handle `didCancel`.
- Track chunk bases for markers (`byteSampleOffset` is in bytes and per chunk). Time sentences with NLTokenizer + first word marker. Ignore `.sentence` marks, or use them only as a debug cross-check.
- Voice selection: rank by quality, then family, then locale. Persist the identifier but resolve it defensively. Hide novelty voices. Ask for Personal Voice authorization from the app.
- Keep pause lengths as tunables (0.8 s / 0.4 s here).

**Encoding module**
- Canonical PCM: Float32 mono non-interleaved. Pick the rate once per job, ideally the voice's native rate, so the common voices never resample. The spike uses 22050 Hz. Revisit once Premium voices are measured, since they may deliver 24 kHz or more. Convert with one `AVAudioConverter` per utterance and flush it at `didFinish`.
- Stream into `AVAudioFile` with AAC at 64 kbps mono (about 29.5 MB/hour). Write to a temp file, `close()` it, add metadata with a passthrough `AVAssetExportSession` (iTunes identifiers only), then atomically replace the destination.
- Chapter markers and cover art were not tested here. They are the next thing to check on the same passthrough export, or use AVAssetWriter if the export session cannot write chapter tracks.

## How to run (README)

```sh
cd Spikes/SpeechSpike
swift run SpeechSpike voices                       # list English voices + best default
swift run SpeechSpike                              # render the sample -> output/sample.m4a + output/sample.timings.json
swift run SpeechSpike render --voice com.apple.eloquence.en-US.Eddy --output sample-Eddy
swift run SpeechSpike render --text-file ~/chapter.txt --output chapter
swift run SpeechSpike render --repeat 10 --output stress   # ~5,000-word stress test
swift run SpeechSpike inspect output/sample.m4a    # duration + metadata
afinfo output/sample.m4a                           # format / bitrate / duration

# measurements (release build + peak RSS)
swift build -c release && /usr/bin/time -l .build/release/SpeechSpike render --repeat 10 --output stress
```

Options: `--voice <identifier>`, `--text-file <path>` (paragraphs separated by blank lines; a short first line without final punctuation is treated as a heading), `--repeat N`, `--output <name>`, `--no-metadata`, `--timing-source words|sentence`.
Debug env vars: `SPIKE_DEBUG=1` logs every chunk boundary and marker; `SPIKE_TIMEOUT=<seconds>` overrides the 60 s watchdog.

### Installing Enhanced / Premium voices

System Settings → Accessibility → Spoken Content → System Voice → **Manage Voices…** → pick a language (for example English (United States)) → click the download button next to a voice marked "(Enhanced)" or "(Premium)" (for example Ava (Premium), Zoe (Premium), Evan (Enhanced)). They are several hundred MB each. Once installed, `swift run SpeechSpike voices` lists them with quality `enhanced`/`premium`, and `render` picks the best one automatically.

## Re-run with a Premium voice (Jamie, en-GB)

Voice: Jamie (Premium), identifier `com.apple.voice.premium.en-GB.Malcolm` (the identifier name differs from the display name).

| Run | Words | Audio | Wall time | Speed | Size per hour | Peak memory |
|---|---|---|---|---|---|---|
| Jamie, sample | 502 | 150.5 s | 2.46 s | 61x | 29.0 MB | 51.6 MB |
| Jamie, stress | 5,002 | 24.9 min | 21.1 s | 71x | 28.9 MB | 53.7 MB |

- Same buffer format as the modern compact voices: 22,050 Hz, mono, Float32. No new conversion path needed.
- Sentence markers were delivered for all paragraphs; word-marker timing remains the default.
- No watchdog timeouts, timings monotonic, memory flat.
- Premium is roughly 25-40% slower than Samantha but still about 70x real time: a 100,000-word book (~8 h) renders in about 7 minutes.

Verdict unchanged: GO, with Premium voices as the recommended default.
