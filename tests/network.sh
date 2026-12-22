#!/bin/bash
# Dictates through a real LiteLLM with the extension from litellm/ and a
# stand-in for Gemini, once for every way it can go wrong. Takes about a
# minute. Needs `pip install 'litellm[proxy]'`.
#
#     CORETESTS=<compiled tests/CoreTests.swift> ./tests/network.sh
set -euo pipefail

cd "$(dirname "$0")/.."
PYTHON="${PYTHON:-python3}"
LITELLM="${LITELLM:-litellm}"
WORK="$(mktemp -d)"
GATEWAY="" MOCK="" PLAIN=""
trap 'kill $GATEWAY $MOCK $PLAIN 2>/dev/null || true; rm -rf "$WORK"' EXIT

free_port() { "$PYTHON" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
wait_for() { for _ in $(seq 1 450); do (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null && return 0; sleep 0.2; done; return 1; }

if [[ -z "${CORETESTS:-}" ]]; then
    CORETESTS="$WORK/coretests"
    swiftc -swift-version 5 -parse-as-library -o "$CORETESTS" Sources/OpenWhisper/Core/*.swift tests/CoreTests.swift
fi

PORT="$(free_port)" GOOGLE="$(free_port)" BARE="$(free_port)"
GEMINI_LIVE_BASE="ws://127.0.0.1:$GOOGLE" GEMINI_API_KEY=test LITELLM_MASTER_KEY=sk-test PYTHONDONTWRITEBYTECODE=1 \
    "$LITELLM" --config litellm/config.yaml --host 127.0.0.1 --port "$PORT" >"$WORK/litellm.log" 2>&1 &
GATEWAY=$!
# A LiteLLM as it is before somebody installs the extension.
grep -v callbacks litellm/config.yaml | sed 's/^litellm_settings:/litellm_settings: {}/' >"$WORK/bare.yaml"
GEMINI_API_KEY=test LITELLM_MASTER_KEY=sk-test "$LITELLM" --config "$WORK/bare.yaml" --host 127.0.0.1 --port "$BARE" >"$WORK/bare.log" 2>&1 &
PLAIN=$!
wait_for "$PORT" || { tail -40 "$WORK/litellm.log"; exit 1; }

FAILED=0
for scenario in normal slow_setup empty_final truncated_final drop_midway never_final silence refuse_key bad_key not_installed; do
    mock="$scenario" key=sk-test port="$PORT"
    case "$scenario" in silence | bad_key | not_installed) mock=normal ;; esac
    if [[ "$scenario" == bad_key ]]; then key=sk-wrong; fi
    if [[ "$scenario" == not_installed ]]; then port="$BARE"; wait_for "$BARE" || { tail -40 "$WORK/bare.log"; exit 1; }; fi
    MOCK_SCENARIO="$mock" "$PYTHON" -B litellm/mock_gemini.py --port "$GOOGLE" >"$WORK/mock.log" 2>&1 &
    MOCK=$!
    wait_for "$GOOGLE" || { cat "$WORK/mock.log"; exit 1; }
    MOCK_SERVER="http://127.0.0.1:$port" MOCK_SCENARIO="$scenario" MOCK_KEY="$key" NETWORK_ONLY=1 "$CORETESTS" || FAILED=1
    kill "$MOCK"; wait "$MOCK" 2>/dev/null || true
    MOCK=""
done
[[ "$FAILED" == 0 ]] || { echo "--- litellm"; tail -60 "$WORK/litellm.log"; }
exit "$FAILED"
