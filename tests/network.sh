#!/bin/bash
# Dictates against a stand-in for Gemini, once for every way it can go wrong:
# straight to it, as with a key from Google, and through a real LiteLLM with
# the extension from litellm/. Takes about a minute.
#
#     CORETESTS=<compiled core tests> ./tests/network.sh
#
# Any build of the core tests will do, the Swift one (tests/CoreTests.swift,
# compiled here if CORETESTS is not set) and the C# one (windows/Tests/
# CoreTests). They agree on these variables:
#
#     NETWORK_ONLY=1                 no logic tests
#     MOCK_SCENARIO, MOCK_KEY        what to expect, and the key to use
#     MOCK_SERVER=<address>          through this LiteLLM, or
#     MOCK_GOOGLE=1                  without one, to OPENWHISPER_GEMINI_BASE
#
# ONLY=direct needs Python with `websockets` and nothing else, and also runs in
# the bash of Git for Windows. ONLY=server is the other half. LiteLLM comes
# with `pip install 'litellm[proxy]'`.
set -euo pipefail

cd "$(dirname "$0")/.."
PYTHON="${PYTHON:-python3}"
LITELLM="${LITELLM:-litellm}"
ONLY="${ONLY:-all}"
WORK="$(mktemp -d)"
GATEWAY="" BARE_GATEWAY="" LANES=""
trap 'kill $GATEWAY $BARE_GATEWAY $LANES 2>/dev/null || true; rm -rf "$WORK" || true' EXIT
export PYTHONDONTWRITEBYTECODE=1 NETWORK_ONLY=1

free_port() { "$PYTHON" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])' | tr -d '\r'; }
wait_for() { for _ in $(seq 1 450); do (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null && return 0; sleep 0.2; done; return 1; }

if [[ -z "${CORETESTS:-}" ]]; then
    CORETESTS="$WORK/coretests"
    swiftc -swift-version 5 -parse-as-library -o "$CORETESTS" Sources/OpenWhisper/Core/*.swift tests/CoreTests.swift
fi

# with_mock <what Gemini does> <port> <command>: the stand-in lives as long as
# the command. In a subshell, so that it is gone after every exit.
with_mock() (
    mock="$1" port="$2"
    shift 2
    MOCK_SCENARIO="$mock" "$PYTHON" -B litellm/mock_gemini.py --port "$port" >"$WORK/mock-$port.log" 2>&1 &
    trap "kill $! 2>/dev/null || true; wait $! 2>/dev/null || true" EXIT
    wait_for "$port" || { cat "$WORK/mock-$port.log"; exit 1; }
    "$@"
)

# note <name> <command>: keeps the output for the end, and whether it failed.
note() {
    local name="$1"
    shift
    "$@" >"$WORK/$name.out" 2>&1 || echo "$name" >>"$WORK/failed"
}

# ------------------------------------------------------------ straight to Google

direct() { MOCK_GOOGLE=1 OPENWHISPER_GEMINI_BASE="ws://127.0.0.1:$2" MOCK_SCENARIO="$1" MOCK_KEY=test "$CORETESTS"; }

# These two look at the clock, so nothing else runs beside them.
direct_timed() {
    local scenario port
    for scenario in normal slow_setup; do
        port="$(free_port)"
        note "1-direct-$scenario" with_mock "$scenario" "$port" direct "$scenario" "$port"
    done
}

# Everyone has a stand-in of his own, so all of them at the same time.
direct_lane() {
    local scenario mock port
    for scenario in empty_final truncated_final drop_midway never_final silence refuse_key; do
        mock="$scenario" port="$(free_port)"
        if [[ "$scenario" == silence ]]; then mock=normal; fi
        note "1-direct-$scenario" with_mock "$mock" "$port" direct "$scenario" "$port" &
    done
    wait
}

# ------------------------------------------------------------ through LiteLLM

server() { MOCK_SERVER="http://127.0.0.1:$2" MOCK_SCENARIO="$1" MOCK_KEY="$3" "$CORETESTS"; }

harmless() {
    local running=""
    note 2-server-normal server normal "$PORT" sk-test & running="$running $!"
    note 2-server-silence server silence "$PORT" sk-test & running="$running $!"
    note 2-server-bad_key server bad_key "$PORT" sk-wrong & running="$running $!"
    note 2-server-not_installed server not_installed "$BARE" sk-test & running="$running $!"
    # Not a bare `wait`: that would wait for the stand-in too.
    wait $running
}

# LiteLLM knows one address for Gemini, so faults come one after the other.
server_lane() {
    local scenario
    with_mock normal "$GOOGLE" harmless || echo "2-server-mock" >>"$WORK/failed"
    for scenario in slow_setup empty_final truncated_final drop_midway never_final refuse_key; do
        note "2-server-$scenario" with_mock "$scenario" "$GOOGLE" server "$scenario" "$PORT" sk-test
    done
}

if [[ "$ONLY" != direct ]]; then
    PORT="$(free_port)" GOOGLE="$(free_port)" BARE="$(free_port)"
    GEMINI_LIVE_BASE="ws://127.0.0.1:$GOOGLE" GEMINI_API_KEY=test LITELLM_MASTER_KEY=sk-test \
        "$LITELLM" --config litellm/config.yaml --host 127.0.0.1 --port "$PORT" >"$WORK/litellm.log" 2>&1 &
    GATEWAY=$!
    # A LiteLLM as it is before somebody installs the extension.
    grep -v callbacks litellm/config.yaml | sed 's/^litellm_settings:/litellm_settings: {}/' >"$WORK/bare.yaml"
    GEMINI_API_KEY=test LITELLM_MASTER_KEY=sk-test \
        "$LITELLM" --config "$WORK/bare.yaml" --host 127.0.0.1 --port "$BARE" >"$WORK/bare.log" 2>&1 &
    BARE_GATEWAY=$!
    # Before anything else: their start takes all the processor there is, and
    # the scenarios look at the clock.
    wait_for "$PORT" || { tail -40 "$WORK/litellm.log"; exit 1; }
    wait_for "$BARE" || { tail -40 "$WORK/bare.log"; exit 1; }
fi
if [[ "$ONLY" != server ]]; then direct_timed; fi
if [[ "$ONLY" != direct ]]; then server_lane & LANES="$LANES $!"; fi
if [[ "$ONLY" != server ]]; then direct_lane & LANES="$LANES $!"; fi
for lane in $LANES; do wait "$lane"; done
LANES=""

for file in "$WORK"/*.out; do cat "$file"; done
[[ -e "$WORK/failed" ]] || { echo; echo "every scenario passed"; exit 0; }
[[ "$ONLY" == direct ]] || { echo "--- litellm"; tail -60 "$WORK/litellm.log"; }
echo; echo "failed:"; sort "$WORK/failed"
exit 1
