#!/bin/bash
# Runs `swift test`. With Command Line Tools only (no Xcode), Swift Testing lives in a
# non-default location, so add its framework/dylib paths. Harmless when Xcode is installed.
set -euo pipefail
cd "$(dirname "$0")/.."
D=/Library/Developer/CommandLineTools/Library/Developer
if [[ "$(xcode-select -p)" == "/Library/Developer/CommandLineTools" && -d "$D/Frameworks/Testing.framework" ]]; then
  exec swift test \
    -Xswiftc -F -Xswiftc "$D/Frameworks" \
    -Xlinker -F -Xlinker "$D/Frameworks" \
    -Xlinker -rpath -Xlinker "$D/Frameworks" \
    -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
fi
exec swift test "$@"
