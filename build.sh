#!/bin/bash
# Builds OpenWhisper.app from the Swift sources.
#
# Needs the Xcode command line tools (swiftc), not Xcode itself:
#
#     xcode-select --install
#
# Usage:
#     ./build.sh                 -> builds into /Applications
#     ./build.sh ~/Applications  -> builds somewhere else
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
DEST="${1:-/Applications}"
APP="$DEST/OpenWhisper.app"
NAME="OpenWhisper"

command -v swiftc >/dev/null 2>&1 || {
    echo "swiftc is missing. Install the Xcode command line tools:" >&2
    echo "    xcode-select --install" >&2
    exit 1
}

SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done < <(find "$ROOT/Sources/OpenWhisper" -name '*.swift' | sort)
BUILD="$(mktemp -d)"

# Both architectures when the SDK can manage it, so one download runs on
# Apple Silicon and Intel alike.
slice() {
    local arch=$1
    swiftc -O -whole-module-optimization -swift-version 5 -parse-as-library \
        -target "${arch}-apple-macos13.0" \
        -o "$BUILD/$NAME-$arch" \
        "${SOURCES[@]}"
}

# Side by side: two compilers take hardly longer than one.
echo "compiling…"
slice arm64 & ARM=$!
INTEL=""
if [[ "${OPENWHISPER_UNIVERSAL:-1}" == "1" ]]; then
    slice x86_64 >"$BUILD/x86.log" 2>&1 & INTEL=$!
fi
wait "$ARM"
BINARIES=("$BUILD/$NAME-arm64")
if [[ -n "$INTEL" ]]; then
    if wait "$INTEL"; then
        BINARIES+=("$BUILD/$NAME-x86_64")
    elif [[ "${OPENWHISPER_REQUIRE_UNIVERSAL:-0}" == "1" ]]; then
        cat "$BUILD/x86.log" >&2
        exit 1
    else
        echo "  (without Intel: this toolchain cannot build for it)"
    fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$NAME"

[[ -f "$ROOT/assets/AppIcon.icns" ]] && cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/"

# The server half: the app hands these files out on its Connection page.
mkdir -p "$APP/Contents/Resources/server"
for file in openwhisper_live.py config.yaml docker-compose.yml; do
    cp "$ROOT/litellm/$file" "$APP/Contents/Resources/server/"
done

mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/de.lproj"
cat > "$APP/Contents/Resources/de.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "OpenWhisper hört nur zu, während du diktierst, und schickt die Aufnahme an deinen eigenen LiteLLM-Server.";
"NSLocalNetworkUsageDescription" = "Wenn dein LiteLLM-Server im Heimnetz steht, verbindet sich OpenWhisper direkt mit ihm.";
STRINGS

VERSION="$(cat "$ROOT/VERSION" 2>/dev/null || echo 1.0.0)"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>OpenWhisper</string>
  <key>CFBundleDisplayName</key><string>OpenWhisper</string>
  <key>CFBundleIdentifier</key><string>com.saschazesiger.OpenWhisper</string>
  <key>CFBundleExecutable</key><string>OpenWhisper</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <!-- A menu bar app: no dock icon, no app switcher entry. -->
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>OpenWhisper only listens while you dictate, and sends the recording to your own LiteLLM server.</string>
  <key>NSLocalNetworkUsageDescription</key><string>If your LiteLLM server is in your home network, OpenWhisper connects to it directly.</string>
  <!-- The server's address is the user's choice, and in a home network that
       is often plain http. The app warns when it is http on the internet. -->
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST

# Ad-hoc signature. Without any signature macOS refuses to launch the app at
# all; with this one it launches, and the Accessibility permission sticks to
# this exact build.
#
# The entitlements file is not optional. The hardened runtime blocks the
# microphone unless the app carries com.apple.security.device.audio-input,
# and it does so before the permission dialog would appear - which leaves
# the user with an app that is missing from the Microphone list and no way
# to add it.
# Which identity to sign with, in order of preference:
#
#   1. MACOS_IDENTITY, if set: a Developer ID for a real release.
#   2. The local certificate from tools/make-signing-cert.sh, if it exists.
#   3. Ad hoc.
#
# The difference matters more than it looks. An ad-hoc signature makes the
# designated requirement a hash of the build:
#
#     designated => cdhash H"06eed750..."
#
# so every rebuild is a different app to macOS, and every permission granted
# under Privacy & Security stops matching, silently, with the switch still
# on. Any certificate, even self-signed, makes it:
#
#     designated => identifier "com.saschazesiger.OpenWhisper"
#                   and certificate leaf = H"ecfa28d5..."
#
# which stays the same for every build you ever make.
LOCAL_CERT="OpenWhisper Local Signing"
IDENTITY="${MACOS_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-certificate -c "$LOCAL_CERT" >/dev/null 2>&1; then
    IDENTITY="$LOCAL_CERT"
fi
IDENTITY="${IDENTITY:--}"

if [[ "$IDENTITY" == "-" ]]; then
    echo "signing ad hoc - permissions will need granting again after every rebuild;"
    echo "  run ./tools/make-signing-cert.sh once to stop that"
else
    echo "signing as: $IDENTITY"
fi

codesign --force --deep --sign "$IDENTITY" --options runtime \
    --entitlements "$ROOT/packaging/OpenWhisper.entitlements" "$APP" >/dev/null 2>&1 \
    || echo "warning: could not sign the app" >&2

if ! codesign -d --entitlements - "$APP" 2>/dev/null | grep -q audio-input; then
    echo "warning: the microphone entitlement is missing - recording would be refused" >&2
fi

rm -rf "$BUILD"
echo "built $APP"
