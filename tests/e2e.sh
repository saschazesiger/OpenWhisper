#!/bin/bash
# Dictates with the finished app: a computer voice into a virtual microphone,
# a stand-in for Gemini, and at the end a text field that has to contain the
# sentence. Straight to "Google", the way most people use it. With
# E2E_THROUGH=server a real LiteLLM with the extension sits in between.
#
# Made for the build machines of GitHub. It presses keys and moves the mouse,
# so do not run it on a Mac you are working on.
#
#     ./tests/e2e.sh <OpenWhisper.app> <folder for the film and the logs>
set -euo pipefail

cd "$(dirname "$0")/.."
APP="$1" OUT="$2" THROUGH="${E2E_THROUGH:-google}"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
STARTED=()
trap 'kill "${STARTED[@]}" 2>/dev/null || true; rm -rf "$WORK"' EXIT
wait_for() { for _ in $(seq 1 450); do (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null && return 0; sleep 0.2; done; return 1; }

swiftc -swift-version 5 -parse-as-library -o "$WORK/tester" tests/e2e.swift & COMPILER=$!
say -v Anna -o "$WORK/voice.aiff" "Ähm, also ich wollte, äh, kurz fragen, ob wir uns morgen um zehn Uhr treffen können. Und dann noch etwas anderes, nämlich wie wir das mit dem Budget machen wollen." \
    || say -o "$WORK/voice.aiff" "I wanted to ask whether we could meet tomorrow at ten. And there is something else about the budget."

MOCK_SCENARIO=normal python3 -B litellm/mock_gemini.py --port 9931 >"$OUT/gemini.log" 2>&1 & GOOGLE=$!; STARTED+=("$GOOGLE")
if [[ "$THROUGH" == server ]]; then
    GEMINI_LIVE_BASE=ws://127.0.0.1:9931 GEMINI_API_KEY=test LITELLM_MASTER_KEY=sk-e2e \
        litellm --config litellm/config.yaml --host 127.0.0.1 --port 4031 >"$OUT/litellm.log" 2>&1 & STARTED+=($!)
    export OPENWHISPER_SERVER=http://127.0.0.1:4031 OPENWHISPER_KEY=sk-e2e
else
    export OPENWHISPER_GEMINI_BASE=ws://127.0.0.1:9931 OPENWHISPER_GOOGLE_KEY=e2e-not-a-real-key
fi
if [[ "${SHOTS_VIRTUAL_DISPLAY:-0}" == "1" ]]; then
    clang -fobjc-arc -framework Cocoa -o "$WORK/display" tools/virtual-display.m
    "$WORK/display" & STARTED+=($!)
fi
wait "$COMPILER"
wait_for 9931
[[ "$THROUGH" != server ]] || wait_for 4031 || { tail -40 "$OUT/litellm.log"; exit 1; }

OPENWHISPER_DATA="$OUT/data" OPENWHISPER_LANG=de OPENWHISPER_MOTION=1 \
    "$APP/Contents/MacOS/OpenWhisper" >"$OUT/app.log" 2>&1 & PID=$!
STARTED+=("$PID")
sleep 2
screencapture -v -V 58 -x "$OUT/film.mov" >/dev/null 2>&1 & STARTED+=($!)

RESULT=0
APP_PID="$PID" GOOGLE_PID="$GOOGLE" DATA="$OUT/data" VOICE="$WORK/voice.aiff" "$WORK/tester" || RESULT=1
pkill -f "mock_gemini.py --port 9931" || true
wait "${STARTED[$((${#STARTED[@]} - 1))]}" || true
echo; echo "--- the app"
cp ~/Library/Logs/OpenWhisper.log "$OUT/" && cat "$OUT/OpenWhisper.log"
cat "$OUT/app.log"
exit "$RESULT"
