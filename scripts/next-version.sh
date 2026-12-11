#!/bin/bash
# Works out the version of the next release from the git tags and Resources/Info.plist. Changes nothing.
# Usage: scripts/next-version.sh [patch|minor|major]   (default: patch)
#
# Prints key=value lines, ready for $GITHUB_OUTPUT:
#   release   false if a version tag already contains the current commit, so there is nothing to release
#   version   X.Y.Z, without the "v" (for release=false: the highest version that has this commit)
#   build     number of commits up to here, for CFBundleVersion
#   previous  the highest existing version tag, empty before the first release
#
# The version is the highest vX.Y.Z tag with the chosen part raised by one. CFBundleShortVersionString in
# Info.plist is used instead when there is no tag yet, or when it was raised by hand above that result.
set -euo pipefail
cd "$(dirname "$0")/.."

BUMP="${1:-patch}"
NUMBER='(0|[1-9][0-9]*)'
VERSION_PATTERN="^$NUMBER\.$NUMBER\.$NUMBER\$"

fail() { echo "next-version: $1" >&2; exit 1; }

case "$BUMP" in patch|minor|major) ;; *) fail "unknown bump '$BUMP', use patch, minor or major" ;; esac
[[ "$(git rev-parse --is-shallow-repository)" == "false" ]] || fail "needs the full git history and tags"

PLIST_VERSION="$(python3 -c 'import plistlib, sys
print(plistlib.load(open(sys.argv[1], "rb"))["CFBundleShortVersionString"])' Resources/Info.plist)"
[[ "$PLIST_VERSION" =~ $VERSION_PATTERN ]] || fail "version '$PLIST_VERSION' in Info.plist is not X.Y.Z"

# Highest version among the tags that `git tag "$@"` lists, without the "v". Ignores tags such as v1.0.0-beta.
highest_version() {
  local tags
  tags="$(git tag --list 'v*' --sort=-v:refname "$@")"
  sed 's/^v//' <<<"$tags" | grep -E -m1 "$VERSION_PATTERN" || true
}

LATEST="$(highest_version)"
RELEASED="$(highest_version --contains HEAD)"

if [[ -n "$RELEASED" ]]; then
  RELEASE=false
  VERSION="$RELEASED"
elif [[ -z "$LATEST" ]]; then
  RELEASE=true
  VERSION="$PLIST_VERSION"
else
  RELEASE=true
  IFS=. read -r MAJOR MINOR PATCH <<<"$LATEST"
  case "$BUMP" in
    patch) VERSION="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    minor) VERSION="$MAJOR.$((MINOR + 1)).0" ;;
    major) VERSION="$((MAJOR + 1)).0.0" ;;
  esac
  VERSION="$(printf '%s\n' "$VERSION" "$PLIST_VERSION" | sort -V | tail -n1)"
fi

echo "release=$RELEASE"
echo "version=$VERSION"
echo "build=$(git rev-list --count HEAD)"
echo "previous=${LATEST:+v$LATEST}"
