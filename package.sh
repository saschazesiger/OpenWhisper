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

# Explicitly ad hoc unless a real identity was named. build.sh would
# otherwise pick up the local development certificate, and a release signed
# with a key that exists on exactly one machine can never be reproduced —
# nor updated by CI without breaking every permission its users granted.
MACOS_IDENTITY="${MACOS_IDENTITY:--}" ./build.sh "$STAGE" >/dev/null
echo "built OpenWhisper.app ($(du -sh "$STAGE/OpenWhisper.app" | cut -f1))"

# ---- Signing, if an identity is available.
#
# Without one the app is ad-hoc signed: macOS shows a warning on first launch
# (the README explains the two clicks around it), and — less obviously — the
# app's identity changes with every release, so everyone who updates has to
# grant Accessibility again. Setting MACOS_IDENTITY fixes the second problem
# even with a self-signed certificate; a Developer ID plus notarisation fixes
# both.
if [[ -n "${MACOS_IDENTITY:-}" && "${MACOS_IDENTITY}" != "-" ]]; then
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

if [[ -n "${MACOS_IDENTITY:-}" && "${MACOS_IDENTITY}" != "-" ]]; then
    codesign --force --sign "$MACOS_IDENTITY" "$DIST/OpenWhisper-$VERSION.dmg"
fi

rm -rf "$STAGE" "$DMGROOT"
ls -lh "$DIST"
