#!/bin/bash
# Builds and launches AudioApp. Usage: scripts/run.sh [--debug]
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$(scripts/build-app.sh "$@" | tail -n1)"
open "$APP"
