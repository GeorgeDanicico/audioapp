#!/bin/bash
# Builds AudioApp and wraps it into a signed .app bundle at build/AudioApp.app.
# Usage: scripts/build-app.sh [--debug]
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
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - \
  --entitlements Resources/AudioApp.entitlements \
  --options runtime "$APP"

echo "$PWD/$APP"
