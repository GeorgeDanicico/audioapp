#!/bin/bash
# Measures the Kokoro and Apple voices with the app's own pipeline. Every measurement is a new process, and they
# run one after another. Usage: measure.sh [FOLDER_WITH_KOKORO_MODEL]
# The model folder is cloned first, so the original is only read. Without a folder the model is downloaded (1 GB).
# Keep the lid open: the benchmark stops when the Mac sleeps.
set -euo pipefail
cd "$(dirname "$0")"

RUNS="${RUNS:-6}"
KOKORO_VOICES=(kokoro.af_heart kokoro.am_michael kokoro.bf_emma kokoro.bm_george)
# Voices that are not installed are skipped.
APPLE_VOICES=(
  com.apple.voice.premium.en-US.Ava
  com.apple.voice.enhanced.en-US.Evan
  com.apple.voice.compact.en-US.Samantha
  com.apple.voice.premium.en-GB.Malcolm
  com.apple.voice.compact.en-GB.Daniel
)

swift build -c release
BIN="$(swift build -c release --show-bin-path)/VoiceBenchmark"
INSTALLED="$("$BIN" voices)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
MODEL="$WORK/Kokoro"
if [[ -n "${1:-}" ]]; then cp -Rc "$1" "$MODEL"; fi

echo "== $(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize) / 1073741824)) GB, macOS $(sw_vers -productVersion)"
pmset -g batt | head -1
echo "== First load of this copy of the model"
"$BIN" load --model "$MODEL"
echo "== Later loads"
for _ in 1 2 3 4 5; do "$BIN" load --model "$MODEL"; done

# New processes on purpose: this is what the first chapters after an install wait for.
echo "== First use: Core ML prepares the parts for each sentence length once"
for text in meditations pride; do
  "$BIN" render --voice "${KOKORO_VOICES[0]}" --text "texts/$text.txt" --runs 2 --model "$MODEL"
done

mkdir -p output/samples
echo "== Samples, in output/samples"
for voice in "${KOKORO_VOICES[@]}" "${APPLE_VOICES[@]}"; do
  grep -qw -- "$voice" <<< "$INSTALLED" || { echo "skipped, not installed: $voice"; continue; }
  "$BIN" render --voice "$voice" --text texts/sample.txt --model "$MODEL" --output "output/samples/$voice.m4a" | grep '^voice'
done

for text in meditations pride; do
  echo "== Rendering times, $text"
  for voice in "${KOKORO_VOICES[@]}" "${APPLE_VOICES[@]}"; do
    grep -qw -- "$voice" <<< "$INSTALLED" || continue
    "$BIN" render --voice "$voice" --text "texts/$text.txt" --runs "$RUNS" --model "$MODEL"
  done
done

echo "== Long chapter: the Meditations text 10 times"
for voice in kokoro.af_heart com.apple.voice.premium.en-US.Ava; do
  grep -qw -- "$voice" <<< "$INSTALLED" || continue
  "$BIN" render --voice "$voice" --text texts/meditations.txt --repeat 10 --runs 3 --model "$MODEL"
done
