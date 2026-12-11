#!/bin/bash
# Builds AudioApp and wraps it into a signed .app bundle at build/AudioApp.app.
# Usage: scripts/build-app.sh [--debug]
# Optional: AUDIOAPP_VERSION (X.Y.Z) and AUDIOAPP_BUILD (a number) replace the versions from Info.plist.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
[[ "${1:-}" == "--debug" ]] && CONFIG=debug

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/AudioApp.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AudioApp" "$APP/Contents/MacOS/AudioApp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -n "${AUDIOAPP_VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "$AUDIOAPP_VERSION" "$APP/Contents/Info.plist"
fi
if [[ -n "${AUDIOAPP_BUILD:-}" ]]; then
  plutil -replace CFBundleVersion -string "$AUDIOAPP_BUILD" "$APP/Contents/Info.plist"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SwiftPM resource bundles of dependencies (FluidAudio's). Bundle.module finds them in Contents/Resources.
for bundle in "$BIN_DIR"/*.bundle; do
  [[ -e "$bundle" ]] || continue
  # Only LuxTTS reads this one, and the app does not use LuxTTS. Its data comes from eSpeak NG (GPL-3.0), so it
  # must not be in a build that is distributed.
  [[ "$(basename "$bundle")" == FluidAudio_LuxTtsG2pResources.bundle ]] && continue
  cp -R "$bundle" "$APP/Contents/Resources/"
done

codesign --force --sign - \
  --entitlements Resources/AudioApp.entitlements \
  --options runtime "$APP"

echo "$PWD/$APP"
