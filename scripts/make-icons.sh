#!/bin/bash
# Regenerates Resources/AppIcon.icns from the logo drawing in Sources/AudioApp/LogoArt.swift.
# Usage: scripts/make-icons.sh [preview-dir]   (preview-dir also gets 1024 px and menu bar previews)
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swiftc -O -o "$WORK/make-icons" scripts/icon/main.swift Sources/AudioApp/LogoArt.swift
"$WORK/make-icons" "$WORK/AppIcon.iconset" ${1:+"$1"}
iconutil -c icns -o Resources/AppIcon.icns "$WORK/AppIcon.iconset"
if [[ -n "${1:-}" ]]; then cp "$WORK/AppIcon.iconset/icon_512x512@2x.png" "$1/app-icon-1024.png"; fi
echo "$PWD/Resources/AppIcon.icns"
