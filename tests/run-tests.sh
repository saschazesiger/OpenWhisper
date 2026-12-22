#!/bin/bash
# Runs the tests.
#
#   tests/CoreTests.swift   pure logic, on macOS and Linux
#   tests/SelfTest.swift    what needs AppKit, on macOS only
#
# The network part of the core tests needs a server, see tests/network.sh.
set -euo pipefail

cd "$(dirname "$0")/.."
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
OUT="${CORETESTS_OUT:-$BUILD/coretests}"

swiftc -swift-version 5 -parse-as-library -o "$OUT" Sources/OpenWhisper/Core/*.swift tests/CoreTests.swift
"$OUT"

[[ "$(uname)" == "Darwin" ]] || exit 0

SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done \
    < <(find Sources/OpenWhisper -name '*.swift' ! -name App.swift | sort)
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" \
    -o "$BUILD/selftest" "${SOURCES[@]}" tests/SelfTest.swift
OPENWHISPER_DEMO=1 "$BUILD/selftest"
