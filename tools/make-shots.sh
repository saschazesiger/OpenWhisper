#!/bin/bash
# Regenerates docs/screenshots/*.png from the real views.
#
# Compiles the app sources together with tools/shots.swift, which brings its
# own entry point, so App.swift is left out.
set -euo pipefail

cd "$(dirname "$0")/.."
BUILD="$(mktemp -d)"

SOURCES=()
for file in Sources/OpenWhisper/*.swift; do
    [[ "$(basename "$file")" == "App.swift" ]] && continue
    SOURCES+=("$file")
done

swiftc -O -parse-as-library \
    -target arm64-apple-macos13.0 \
    -o "$BUILD/shots" \
    "${SOURCES[@]}" tools/shots.swift

OPENWHISPER_DEMO=1 "$BUILD/shots" docs/screenshots
rm -rf "$BUILD"
