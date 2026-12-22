#!/bin/bash
# One-line install, for people who would rather paste a command than click
# through a security warning:
#
#   curl -fsSL https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.sh | bash
#
# Downloads the latest release, puts OpenWhisper in /Applications and clears
# the quarantine flag, which is the flag that makes macOS complain about
# unsigned apps. Nothing else is touched, and nothing runs as root.
set -euo pipefail

REPO="saschazesiger/OpenWhisper"
DEST="/Applications"

say() { printf '\033[1m%s\033[0m\n' "$*"; }

say "Looking for the latest OpenWhisper release…"
URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
    | grep -o '"browser_download_url": *"[^"]*\.zip"' \
    | head -1 | cut -d'"' -f4)"

if [[ -z "$URL" ]]; then
    echo "No release found yet. Build from source instead:" >&2
    echo "    git clone https://github.com/$REPO.git && cd OpenWhisper && ./build.sh" >&2
    exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Downloading $(basename "$URL")…"
curl -fsSL "$URL" -o "$TMP/OpenWhisper.zip"

say "Unpacking…"
ditto -x -k "$TMP/OpenWhisper.zip" "$TMP/app"

if [[ ! -d "$TMP/app/OpenWhisper.app" ]]; then
    echo "The download did not contain OpenWhisper.app." >&2
    exit 1
fi

if [[ -d "$DEST/OpenWhisper.app" ]]; then
    say "Replacing the copy already in $DEST…"
    pkill -f "$DEST/OpenWhisper.app/Contents/MacOS/OpenWhisper" 2>/dev/null || true
    rm -rf "$DEST/OpenWhisper.app"
fi

say "Installing to $DEST…"
cp -R "$TMP/app/OpenWhisper.app" "$DEST/"

# The quarantine flag is what triggers "Apple could not verify…". Removing it
# on an app you deliberately downloaded is the same decision as pressing
# "Open Anyway" in System Settings, one step earlier.
xattr -dr com.apple.quarantine "$DEST/OpenWhisper.app" 2>/dev/null || true

say "Starting OpenWhisper…"
open "$DEST/OpenWhisper.app"

cat <<'DONE'

OpenWhisper is now in your menu bar and leads you through the setup:
the connection to your LiteLLM server and two permissions.

DONE
