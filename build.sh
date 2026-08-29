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

SOURCES=("$ROOT"/Sources/OpenWhisper/*.swift)
BUILD="$(mktemp -d)"

# Both architectures when the SDK can manage it, so one download runs on
# Apple Silicon and Intel alike.
slice() {
    local arch=$1
    swiftc -O -parse-as-library \
        -target "${arch}-apple-macos13.0" \
        -o "$BUILD/$NAME-$arch" \
        "${SOURCES[@]}"
}

echo "compiling arm64…"
slice arm64
BINARIES=("$BUILD/$NAME-arm64")

if [[ "${OPENWHISPER_UNIVERSAL:-1}" == "1" ]]; then
    echo "compiling x86_64…"
    if slice x86_64 2>"$BUILD/x86.log"; then
        BINARIES+=("$BUILD/$NAME-x86_64")
    else
        echo "  (skipped: this toolchain cannot target Intel — see $BUILD/x86.log)"
    fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$NAME"

[[ -f "$ROOT/assets/AppIcon.icns" ]] && cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/"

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
  <!-- Light appearance only. -->
  <key>NSRequiresAquaSystemAppearance</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <!-- A menu bar app: no dock icon, no app switcher entry. -->
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>OpenWhisper records while you hold your dictation key and sends the audio to OpenRouter to be turned into text.</string>
</dict></plist>
PLIST

# Ad-hoc signature. Without any signature macOS refuses to launch the app at
# all; with this one it launches, and the Accessibility permission sticks to
# this exact build.
#
# The entitlements file is not optional. The hardened runtime blocks the
# microphone unless the app carries com.apple.security.device.audio-input,
# and it does so before the permission dialog would appear — which leaves
# the user with an app that is missing from the Microphone list and no way
# to add it.
# MACOS_IDENTITY is optional and worth setting if you rebuild often. An
# ad-hoc signature has no stable identity, so every rebuild looks like a
# different app to macOS and the Accessibility permission has to be granted
# again. Signing with the same certificate every time — even a self-signed
# one from Keychain Access — keeps the permission across rebuilds.
IDENTITY="${MACOS_IDENTITY:--}"

codesign --force --deep --sign "$IDENTITY" --options runtime \
    --entitlements "$ROOT/packaging/OpenWhisper.entitlements" "$APP" >/dev/null 2>&1 \
    || echo "warning: could not sign the app" >&2

if ! codesign -d --entitlements - "$APP" 2>/dev/null | grep -q audio-input; then
    echo "warning: the microphone entitlement is missing - recording would be refused" >&2
fi

rm -rf "$BUILD"
echo "built $APP"
