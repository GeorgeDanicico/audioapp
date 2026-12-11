#!/bin/bash
# Zips build/AudioApp.app for a release: build/release/AudioApp-X.Y.Z.zip and its .sha256 file.
# Fails if the app does not have the expected version, or if its signature is not valid before or after zipping.
# Usage: scripts/package-app.sh X.Y.Z   (after AUDIOAPP_VERSION=X.Y.Z scripts/build-app.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/package-app.sh X.Y.Z}"
APP=build/AudioApp.app
OUT=build/release
ZIP="AudioApp-$VERSION.zip"

STAMPED="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
if [[ "$STAMPED" != "$VERSION" ]]; then
  echo "package-app: the app has version $STAMPED, expected $VERSION" >&2
  exit 1
fi
codesign --verify --deep --strict --verbose=2 "$APP"

rm -rf "$OUT"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"

# Check the app as a user gets it.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ditto -x -k "$OUT/$ZIP" "$WORK"
codesign --verify --deep --strict --verbose=2 "$WORK/AudioApp.app"

cd "$OUT"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
