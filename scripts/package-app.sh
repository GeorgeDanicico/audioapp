#!/bin/bash
# Packages build/AudioApp.app for a release: build/release/AudioApp-X.Y.Z.dmg and .zip, each with a .sha256 file.
# The disk image also holds a link to /Applications, so the user can drag the app onto it.
# Fails if the app does not have the expected version, or if its signature is not valid before or after packaging.
# Usage: scripts/package-app.sh X.Y.Z   (after AUDIOAPP_VERSION=X.Y.Z scripts/build-app.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/package-app.sh X.Y.Z}"
APP=build/AudioApp.app
OUT=build/release
ZIP="AudioApp-$VERSION.zip"
DMG="AudioApp-$VERSION.dmg"

STAMPED="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
if [[ "$STAMPED" != "$VERSION" ]]; then
  echo "package-app: the app has version $STAMPED, expected $VERSION" >&2
  exit 1
fi
codesign --verify --deep --strict --verbose=2 "$APP"

rm -rf "$OUT"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
cleanup() {
  if [[ -d "$MOUNT/AudioApp.app" ]]; then hdiutil detach -quiet -force "$MOUNT" || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"

mkdir "$WORK/image"
ditto "$APP" "$WORK/image/AudioApp.app"
ln -s /Applications "$WORK/image/Applications"
# hdiutil sometimes fails with "Resource busy" while the system scans the new volume, so try up to three times.
for attempt in 1 2 3; do
  if hdiutil create -quiet -ov -volname AudioApp -srcfolder "$WORK/image" -fs HFS+ -format UDZO "$OUT/$DMG"; then break; fi
  if [[ "$attempt" == 3 ]]; then echo "package-app: could not create $DMG" >&2; exit 1; fi
  sleep 5
done

# Check the app as a user gets it, from the zip and from the disk image.
ditto -x -k "$OUT/$ZIP" "$WORK/unzipped"
codesign --verify --deep --strict --verbose=2 "$WORK/unzipped/AudioApp.app"
hdiutil verify -quiet "$OUT/$DMG"
mkdir "$MOUNT"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$OUT/$DMG"
codesign --verify --deep --strict --verbose=2 "$MOUNT/AudioApp.app"
[[ "$(readlink "$MOUNT/Applications")" == "/Applications" ]]

cd "$OUT"
for file in "$DMG" "$ZIP"; do shasum -a 256 "$file" | tee "$file.sha256"; done
