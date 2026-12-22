#!/bin/bash
# Builds the downloadable files:
#
#   dist/OpenWhisper.dmg   the disk image people double-click
#   dist/OpenWhisper.zip   the same app, for install.sh
#
# Both contain exactly what ./build.sh produces. The names carry no version,
# so that the links in the README always lead to the newest release.
#
# Needs dmgbuild for the window of the disk image: pip install dmgbuild==2.0.0
set -euo pipefail

cd "$(dirname "$0")"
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
# (the README explains the two clicks around it), and the app's identity
# changes with every release, so everyone who updates has to switch
# Accessibility on again. Setting MACOS_IDENTITY fixes the second problem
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
ditto -c -k --keepParent "$STAGE/OpenWhisper.app" "$DIST/OpenWhisper.zip"

# ---- DMG
dmgbuild -s packaging/dmg.py -D app="$STAGE/OpenWhisper.app" OpenWhisper "$DIST/OpenWhisper.dmg"

if [[ -n "${MACOS_IDENTITY:-}" && "${MACOS_IDENTITY}" != "-" ]]; then
    codesign --force --sign "$MACOS_IDENTITY" "$DIST/OpenWhisper.dmg"
fi

rm -rf "$STAGE"
ls -lh "$DIST"
