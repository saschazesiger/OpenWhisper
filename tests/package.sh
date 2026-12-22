#!/bin/bash
# Installs the finished download twice, as people do: from the disk image,
# and with install.sh over a copy that is running. Replaces OpenWhisper in
# /Applications, so it is made for the build machines of GitHub.
#
#     ./tests/package.sh <folder with the dmg and the zip> <folder for a picture>
set -euo pipefail

cd "$(dirname "$0")/.."
[[ "${CI:-}" == true ]] || { echo "This replaces OpenWhisper in /Applications. Set CI=true if you mean it."; exit 1; }
DIST="$(cd "$1" && pwd)" OUT="$2"
APP=/Applications/OpenWhisper.app
LOG=~/Library/Logs/OpenWhisper.log
mkdir -p "$OUT"
ok() { echo "  ok    $*"; }
bad() { echo "  FAIL  $*"; cat "$LOG" 2>/dev/null || true; exit 1; }
running() { pgrep -f "^$APP/Contents/MacOS/OpenWhisper" || true; }
await() { for _ in $(seq 1 75); do "$@" && return 0; sleep 0.2; done; return 1; }

echo "The disk image"
hdiutil attach -nobrowse -quiet "$DIST/OpenWhisper.dmg"
test -d /Volumes/OpenWhisper/OpenWhisper.app && ok "it opens and contains the app" || bad "it opens and contains the app"
[[ "$(readlink /Volumes/OpenWhisper/Applications)" == /Applications ]] && ok "with the way to Applications" || bad "with the way to Applications"
test -s /Volumes/OpenWhisper/.DS_Store && ls /Volumes/OpenWhisper/.background* >/dev/null && ok "and its own window" || bad "and its own window"
open /Volumes/OpenWhisper || true; sleep 4
screencapture -x "$OUT/window.png" || true
rm -rf "$APP"
ditto /Volumes/OpenWhisper/OpenWhisper.app "$APP"
hdiutil detach -quiet -force /Volumes/OpenWhisper
codesign --verify --strict "$APP" && ok "the signature survives the copy" || bad "the signature survives the copy"
[[ "$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)" == "$(cat VERSION)" ]] && ok "the version is $(cat VERSION)" || bad "the version is $(cat VERSION)"
open "$APP"
started() { [[ -n "$(running)" ]] && grep -q -- "---- launched" "$LOG" 2>/dev/null; }
await started && ok "it starts" || bad "it does not start"
sleep 3
first="$(running)"
[[ -n "$first" ]] && ok "and keeps running" || bad "it quit again"
screencapture -x "$OUT/first-launch.png" || true
grep "Accessibility entry" "$LOG" || echo "        (Accessibility is granted here, nothing to remove)"

echo "install.sh over the running copy"
OPENWHISPER_ZIP="file://$DIST/OpenWhisper.zip" bash install.sh
replaced() { local now; now="$(running)"; [[ -n "$now" && "$now" != *"$first"* ]]; }
await replaced && ok "the new copy runs, the old one has gone" || bad "running: $(running), before: $first"
codesign --verify --strict "$APP" && ok "the signature is intact" || bad "the signature is intact"
[[ ! -e /Applications/.OpenWhisper-new.app ]] && ok "nothing is left lying around" || bad "nothing is left lying around"
pkill -f "^$APP/Contents/MacOS/OpenWhisper" || true
