#!/bin/bash
# Compiles the app sources together with the test file and runs them.
set -euo pipefail

cd "$(dirname "$0")/.."
BUILD="$(mktemp -d)"

SOURCES=()
for file in Sources/OpenWhisper/*.swift; do
    [[ "$(basename "$file")" == "App.swift" ]] && continue
    SOURCES+=("$file")
done

swiftc -parse-as-library -target arm64-apple-macos13.0 \
    -o "$BUILD/selftest" "${SOURCES[@]}" tests/SelfTest.swift

OPENWHISPER_DEMO=1 "$BUILD/selftest"
STATUS=$?
rm -rf "$BUILD"
exit $STATUS
