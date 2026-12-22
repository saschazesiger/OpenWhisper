#!/bin/bash
# Installs OpenWhisper, or updates it:
#
#   curl -fsSL https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.sh | bash
#
# Downloads the latest release, puts it into the Applications folder and
# starts it. Nothing runs as root. A download by Terminal does not get the
# quarantine flag, so macOS shows no warning.
set -euo pipefail

# Everything is in a function, so that half a download does nothing.
main() {
    local url="${OPENWHISPER_ZIP:-https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.zip}"
    local folder=/Applications

    [[ "$(uname)" == Darwin ]] || { echo "OpenWhisper needs a Mac." >&2; exit 1; }
    [[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ]] || { echo "OpenWhisper needs macOS 13 or newer." >&2; exit 1; }
    # An account without administrator rights has its own folder.
    [[ -w "$folder" ]] || { folder="$HOME/Applications"; mkdir -p "$folder"; }

    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT

    echo "Downloading OpenWhisper …"
    curl -fL --progress-bar "$url" -o "$TMP/OpenWhisper.zip"
    ditto -x -k "$TMP/OpenWhisper.zip" "$TMP/new"
    codesign --verify --strict "$TMP/new/OpenWhisper.app" || { echo "The download is damaged. Please try again." >&2; exit 1; }
    xattr -dr com.apple.quarantine "$TMP/new/OpenWhisper.app" 2>/dev/null || true

    # Copied next to its place first: a full disk must not cost the version
    # that is already there.
    local fresh="$folder/.OpenWhisper-new.app"
    rm -rf "$fresh"
    ditto "$TMP/new/OpenWhisper.app" "$fresh"
    [[ ! -e "$folder/OpenWhisper.app" ]] || mv "$folder/OpenWhisper.app" "$TMP/old.app"
    mv "$fresh" "$folder/OpenWhisper.app"

    # A copy that is still running saves its work and makes room by itself.
    open -n "$folder/OpenWhisper.app"
    echo "Done. OpenWhisper is open and leads you through the rest."
}

main
