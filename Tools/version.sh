#!/bin/sh
# Prints Typio's version for the current commit, as shell assignments:
#
#   TYPIO_VERSION=1.2.0   the latest vX.Y.Z tag reachable from HEAD
#   TYPIO_BUILD=143       the number of commits, which only ever grows
#
# Nothing is stored in the project, so versions never need editing by hand.
# Tools/release.sh creates the tags.

cd "$(dirname "$0")/.." || exit 1

tag=""
build=1
if git rev-parse --git-dir >/dev/null 2>&1; then
    tag=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
    build=$(git rev-list --count HEAD 2>/dev/null || echo 1)
fi

version=${tag#v}
[ -n "$version" ] || version=0.9.0

echo "TYPIO_VERSION=$version"
echo "TYPIO_BUILD=$build"
