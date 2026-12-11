# Voice benchmark: Kokoro and Apple voices

Measured on 2026-12-11 with a release build on one Mac: Apple M5 (10 cores), 32 GB of memory, macOS 27.2.1 (26B131), on battery power, Low Power Mode off. Swift 6.3.3, FluidAudio 0.18.6. The user's normal apps were open.

The benchmark uses the app's own code: `VoiceRouter` (`KokoroRenderer` or `SpeechRenderer`), then `AudioEncoder`, with the app's recommended settings (22,050 Hz, 64 kbit/s, normal speed). It does not use the app's window, its queue or its PDF steps. The app does not use this package.

## How to run

```sh
Spikes/VoiceBenchmark/measure.sh "$HOME/Library/Application Support/AudioApp/Models/Kokoro"
```

The argument is a folder that already has the Kokoro model. The script makes a temporary copy and only reads the original. Without an argument, the script downloads the model (0.7 GB) to a temporary folder. It needs about 8 minutes. Close other apps, and keep the lid open: the benchmark stops if the Mac sleeps. `RUNS=10` before the command changes the number of runs.

Core ML keeps about 0.7 GB in `~/Library/Caches/VoiceBenchmark` for each copy of the model. Delete this folder after the benchmark.

### Make the samples

`measure.sh` also writes one sample for each voice to `Spikes/VoiceBenchmark/output/samples/`. Git ignores this folder. For only one Apple voice, no model is necessary:

```sh
cd Spikes/VoiceBenchmark
swift run -c release VoiceBenchmark voices
swift run -c release VoiceBenchmark render --voice com.apple.voice.premium.en-US.Ava --text texts/sample.txt --output output/samples/ava.m4a
```

The first command lists the installed voices and their quality. To install a Premium voice, open System Settings > Accessibility > Spoken Content.

**Do not publish the Apple files.** The macOS 27 license (section 2F, "Voices; Live Captions", in `/Library/Documentation/License.lpdf`) permits the system voices for personal, non-commercial use. It excludes recording, publishing and redistribution in a public sharing context, also when no money is involved. Thus this repository has only Kokoro samples. The Kokoro-82M model has the Apache 2.0 license.

## Texts

All three are in the public domain and are in `texts/`.

| File | Text | Words | Sentences |
| --- | --- | --- | --- |
| `sample.txt` | *Meditations*, Book II, the start of section 14 (George Long) | 54 | 3 |
| `meditations.txt` | *Meditations*, Book II, sections 1, 4, 5 and 14 | 502 | 15, long |
| `pride.txt` | *Pride and Prejudice*, the start of chapter 1 | 344 | 26, mostly short |

The chapter title counts as a sentence.

## Rendering times

One process for each voice and text, one after another, 6 runs in each. Run 1 of a process also loads the parts of the model or the voice, so it is separate. "Median" and "range" are for runs 2 to 6. The time contains speech and encoding, not the model load. Speed is audio length divided by time.

### Meditations, 502 words

| Voice | Type | Audio | Run 1 | Median | Range | Speed (range) |
| --- | --- | --- | --- | --- | --- | --- |
| Heart | Kokoro, en-US | 154.76 s | 8.04 s | 7.73 s | 7.72-7.74 s | 20.0× (20.0-20.1) |
| Michael | Kokoro, en-US | 168.83 s | 9.12 s | 8.83 s | 8.80-8.84 s | 19.1× (19.1-19.2) |
| Emma | Kokoro, en-GB | 145.09 s | 7.33 s | 7.00 s | 6.98-7.01 s | 20.7× (20.7-20.8) |
| George | Kokoro, en-GB | 167.30 s | 8.91 s | 8.64 s | 8.64-8.67 s | 19.4× (19.3-19.4) |
| Ava | Apple Premium, en-US | 159.93 s | 3.14 s | 2.42 s | 2.42-2.43 s | 66.1× (65.7-66.2) |
| Evan | Apple Enhanced, en-US | 142.03 s | 2.26 s | 1.57 s | 1.57-1.57 s | 90.5× (90.3-90.6) |
| Samantha | Apple compact, en-US | 144.84 s | 2.05 s | 1.51 s | 1.50-1.51 s | 96.2× (96.0-96.6) |
| Jamie | Apple Premium, en-GB | 152.64 s | 2.77 s | 2.32 s | 2.32-2.34 s | 65.9× (65.3-65.9) |
| Daniel | Apple compact, en-GB | 152.87 s | 1.88 s | 1.54 s | 1.54-1.54 s | 99.2× (99.0-99.5) |

### Pride and Prejudice, 344 words

| Voice | Type | Audio | Run 1 | Median | Range | Speed (range) |
| --- | --- | --- | --- | --- | --- | --- |
| Heart | Kokoro, en-US | 111.12 s | 4.50 s | 4.04 s | 4.03-4.04 s | 27.5× (27.5-27.6) |
| Michael | Kokoro, en-US | 119.57 s | 5.33 s | 4.83 s | 4.83-4.84 s | 24.7× (24.7-24.8) |
| Emma | Kokoro, en-GB | 108.87 s | 4.41 s | 3.90 s | 3.90-3.91 s | 27.9× (27.9-27.9) |
| George | Kokoro, en-GB | 125.07 s | 5.27 s | 4.79 s | 4.78-4.79 s | 26.1× (26.1-26.2) |
| Ava | Apple Premium, en-US | 112.25 s | 3.24 s | 2.58 s | 2.57-2.58 s | 43.5× (43.5-43.6) |
| Evan | Apple Enhanced, en-US | 106.17 s | 2.65 s | 2.01 s | 2.00-2.01 s | 53.0× (52.9-53.0) |
| Samantha | Apple compact, en-US | 106.79 s | 2.48 s | 1.95 s | 1.94-1.96 s | 54.8× (54.6-55.0) |
| Jamie | Apple Premium, en-GB | 113.08 s | 2.79 s | 2.38 s | 2.37-2.38 s | 47.6× (47.5-47.7) |
| Daniel | Apple compact, en-GB | 112.81 s | 2.18 s | 1.85 s | 1.84-1.86 s | 61.1× (60.8-61.3) |

The length of the sentences changes the speed in opposite directions. FluidAudio makes audio of up to 6 seconds on its fastest path, and uses a slower path for longer sentences. The Apple voices were slower with many short paragraphs.

### Long chapter

`meditations.txt` 10 times in one chapter: 5,002 words, 3 runs.

| Voice | Audio | Times | Speed |
| --- | --- | --- | --- |
| Heart | 25.3 min | 77.10, 77.12, 77.38 s | 19.6-19.7× |
| Ava | 26.1 min | 24.39, 23.69, 23.69 s | 64.3-66.2× |

An earlier full measurement gave the same medians within 2 percent for all voices and texts, except this chapter with Heart: 18.4-19.5×.

### Estimate for a full book

This is an estimate, not a measurement. It is for 100,000 words on the same Mac, and it uses the same words per second and speed for the full book.

| Voice | From | Calculation | Time | Audio |
| --- | --- | --- | --- | --- |
| Heart | Long chapter | 100,000 / 5,002 × 77.1 s | 26 min | 8.4 h |
| Heart | *Pride and Prejudice* | 100,000 / 344 × 4.04 s | 20 min | 9.0 h |
| Ava | Long chapter | 100,000 / 5,002 × 23.7 s | 8 min | 8.7 h |
| Ava | *Pride and Prejudice* | 100,000 / 344 × 2.58 s | 12.5 min | 9.1 h |

## Model load and first use

| What | Time | How it was measured |
| --- | --- | --- |
| Later loads | 0.12-0.30 s | All loads in a new process after the first one |
| Download and first load | 46.6 s | One time, from Hugging Face to an empty folder. Most of it is the download, so it depends on the connection. |
| First load after the download | 9.4 s and 9.5 s | Two copies of the downloaded files, without the parts that Core ML compiled on this Mac |
| First render, *Meditations* | 41.2 s and 41.3 s, then 7.7 s | The same two copies |
| First render, *Pride and Prejudice* | 47.6 s and 47.5 s, then 4.1 s | The same two copies, directly after *Meditations* |

Core ML compiles one part of the model for each range of sentence lengths, when a sentence of that length comes for the first time. After these two texts, all seven parts are ready. The one-time work is thus about 9.5 + (41.2 - 7.7) + (47.5 - 4.1) = 86 seconds. A macOS update can make some of this work necessary again.

## Requirements

| Requirement | Number | Source |
| --- | --- | --- |
| macOS | 26 | `Package.swift`: `platforms: [.macOS(.v26)]`. The Kokoro model itself needs macOS 15 (FluidAudio, `Documentation/TTS/KokoroAne.md`). |
| macOS 26.4 and 26.5 | Possible crashes with Kokoro | FluidAudio source, `KokoroAneManager.isBnnsCrashProneOS`. It says that macOS 26.6 corrects the error. Not tested here. |
| Chip | Apple silicon | `README.md` and the release build, which is for arm64. |
| Memory | Up to 1,176 MB for Kokoro | Measured: the highest physical footprint of the benchmark process, all voices and texts. `/usr/bin/time -l` gave the same number in one check. It does not contain memory that macOS uses in other processes, for example for the Neural Engine. No Mac with less than 32 GB was tested. |
| Download | 711 MB | Measured: size of the files, without those made on this Mac |
| Model on disk | 1.36 GB | Measured after both texts, with all parts compiled. It is 0.8 GB directly after the first load. |
| Core ML cache | 719 MB | Measured: `~/Library/Caches/VoiceBenchmark/com.apple.e5rt.e5bundlecache` after one full run of `measure.sh` |
| Other voices | 0.5 MB each | Measured: size of one voice file |
| App | 26 MB | Measured: `build/AudioApp.app` |
| Audio | 27-29 MB for each hour | Calculated from 64 kbit/s and the sample files. While the app makes a chapter, it also needs about 160 MB for each hour of that chapter (16-bit, 22,050 Hz). |
| Network | Only for downloads | Measured: with the network blocked, a voice that is on disk works. A voice that was not used before fails. |

The benchmark process used 17-30 MB with the Apple voices. Do not compare this with Kokoro: macOS can make the Apple speech in a different process, and this was not measured.

### Other Macs

FluidAudio selects a different path for each macOS version:

- **macOS 26**: a part of the work goes to the GPU. FluidAudio gives a download of about 425 MB for this path.
- **macOS 27 or later**: no work goes to the GPU. A part of the model runs on the Neural Engine. FluidAudio calls this part a beta, and tested it only on an M5 Pro. If it cannot run on a chip, FluidAudio uses a slower path.

Thus these measurements are not valid for macOS 26, and they do not include an M1, M2, M3 or M4.
