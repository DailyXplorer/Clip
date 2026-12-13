#!/bin/sh
# Copies Meta's Astryx SwiftUI package (MIT) into Vendor/AstryxApple, at the
# pinned commit, so a rerun gives the same sources. The package is experimental
# upstream and not published, hence a vendored copy instead of a dependency.
#
# To update: set ASTRYX_COMMIT to a newer commit of github.com/meta/astryx,
# run this script, then build and look at the UI in light and dark mode.
#
# Usage: scripts/vendor-astryx.sh   (needs git and network access)
set -eu

ASTRYX_COMMIT=0c1de68c37116a945cd5ca72482464c9cfe6db50
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TARGET="$ROOT/Vendor/AstryxApple"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

git -C "$WORK" init -q
git -C "$WORK" remote add origin https://github.com/meta/astryx.git
git -C "$WORK" sparse-checkout set packages/native/apple
git -C "$WORK" fetch -q --depth 1 --filter=blob:none origin "$ASTRYX_COMMIT"
git -C "$WORK" checkout -q FETCH_HEAD

rm -rf "$TARGET"
mkdir -p "$TARGET"
cp -R "$WORK/packages/native/apple/." "$TARGET/"
# The license sits at the repository root upstream, outside the package.
cp "$WORK/LICENSE" "$TARGET/LICENSE"
printf 'github.com/meta/astryx packages/native/apple at %s\n' "$ASTRYX_COMMIT" > "$TARGET/UPSTREAM"
echo "Vendored Astryx $ASTRYX_COMMIT into Vendor/AstryxApple"
