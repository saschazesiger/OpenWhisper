#!/bin/bash
# Draws the pictures for the documentation from the real views.
#
#     ./tools/make-shots.sh [folder] [en|de]
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-docs/screenshots}"
export OPENWHISPER_LANG="${2:-en}"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done \
    < <(find Sources/OpenWhisper -name '*.swift' ! -name App.swift | sort)
if [[ ! -x "${SHOTS_BINARY:-}" ]]; then
    SHOTS_BINARY="$BUILD/shots"
    swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" \
        -o "$SHOTS_BINARY" "${SOURCES[@]}" tools/shots.swift
fi
OPENWHISPER_DEMO=1 "$SHOTS_BINARY" "$OUT"
