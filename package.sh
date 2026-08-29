#!/bin/bash
# Builds the downloadable files:
#
#   dist/OpenWhisper-<version>.dmg   the disk image people double-click
#   dist/OpenWhisper-<version>.zip   the same app, for install.sh
#
# Both contain exactly what ./build.sh produces.
set -euo pipefail

cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
STAGE="$(mktemp -d)"
DIST="dist"

rm -rf "$DIST"
mkdir -p "$DIST"

./build.sh "$STAGE" >/dev/null
echo "built OpenWhisper.app ($(du -sh "$STAGE/OpenWhisper.app" | cut -f1))"

# ---- Signing, if a Developer ID is available.
#
# Without one the app is ad-hoc signed and macOS shows a warning on first
# launch; the README explains the two clicks around it. With one, set
# MACOS_IDENTITY (and optionally notarise afterwards) and the warning is
# gone for everybody.
if [[ -n "${MACOS_IDENTITY:-}" ]]; then
    echo "signing with $MACOS_IDENTITY"
    codesign --force --deep --options runtime --timestamp \
        --entitlements packaging/OpenWhisper.entitlements \
        --sign "$MACOS_IDENTITY" "$STAGE/OpenWhisper.app"
    codesign --verify --strict --verbose=1 "$STAGE/OpenWhisper.app"
fi

# ---- ZIP (what install.sh downloads)
ditto -c -k --keepParent "$STAGE/OpenWhisper.app" "$DIST/OpenWhisper-$VERSION.zip"

# ---- DMG
DMGROOT="$(mktemp -d)"
cp -R "$STAGE/OpenWhisper.app" "$DMGROOT/"
ln -s /Applications "$DMGROOT/Applications"
cp packaging/dmg-readme.txt "$DMGROOT/Read this first.txt"

hdiutil create -volname "OpenWhisper" -srcfolder "$DMGROOT" -ov -format UDZO \
    -quiet "$DIST/OpenWhisper-$VERSION.dmg"

if [[ -n "${MACOS_IDENTITY:-}" ]]; then
    codesign --force --sign "$MACOS_IDENTITY" "$DIST/OpenWhisper-$VERSION.dmg"
fi

rm -rf "$STAGE" "$DMGROOT"
ls -lh "$DIST"
