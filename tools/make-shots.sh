#!/bin/bash
# Draws the pictures for the documentation from the real views.
#
#     ./tools/make-shots.sh [folder] [en|de|"en de"]
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-docs/screenshots}"
LANGUAGES="${2:-en}"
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

# Sharp pictures need a screen with double density. Where there is none, as on
# a build machine, a virtual one is plugged in for the time being.
if [[ "${SHOTS_VIRTUAL_DISPLAY:-0}" == "1" ]]; then
    clang -fobjc-arc -framework Cocoa -o "$BUILD/display" tools/virtual-display.m
    "$BUILD/display" & DISPLAY_ID=$!
    trap 'kill "$DISPLAY_ID" 2>/dev/null; rm -rf "$BUILD"' EXIT
    sleep 3
fi
for LANGUAGE in $LANGUAGES; do
    TARGET="$OUT"
    if [[ "$LANGUAGES" == *" "* ]]; then TARGET="$OUT/$LANGUAGE"; mkdir -p "$TARGET"; fi
    OPENWHISPER_LANG="$LANGUAGE" OPENWHISPER_DEMO=1 OPENWHISPER_MOTION=1 "$SHOTS_BINARY" "$TARGET"
done
