#!/bin/bash
# Turns logo.svg into the app icon AppIcon.icns.
#
# Only needs what macOS ships with: AppKit rasterises the SVG, iconutil
# packs the sizes. AppIcon.icns is committed, so you only have to run this
# after changing the logo.
set -euo pipefail

cd "$(dirname "$0")"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"

cat > "$ICONSET/../render.swift" <<'SWIFT'
import AppKit

// Every size is rendered from the vector source instead of downscaling one
// big bitmap: the 16 px icon stays crisp that way.
let args = CommandLine.arguments
guard let image = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("cannot read \(args[1])\n".utf8))
    exit(1)
}

for size in [16, 32, 64, 128, 256, 512, 1024] {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: URL(fileURLWithPath: "\(args[2])/\(size).png"))
}
SWIFT

swift "$ICONSET/../render.swift" logo.svg "$ICONSET"

# iconutil expects Apple's naming scheme; @2x is the same pixel count as the
# next size up.
mv "$ICONSET/16.png"   "$ICONSET/icon_16x16.png"
cp "$ICONSET/32.png"   "$ICONSET/icon_16x16@2x.png"
mv "$ICONSET/32.png"   "$ICONSET/icon_32x32.png"
cp "$ICONSET/64.png"   "$ICONSET/icon_32x32@2x.png"
rm -f "$ICONSET/64.png"
mv "$ICONSET/128.png"  "$ICONSET/icon_128x128.png"
cp "$ICONSET/256.png"  "$ICONSET/icon_128x128@2x.png"
mv "$ICONSET/256.png"  "$ICONSET/icon_256x256.png"
cp "$ICONSET/512.png"  "$ICONSET/icon_256x256@2x.png"
mv "$ICONSET/512.png"  "$ICONSET/icon_512x512.png"
mv "$ICONSET/1024.png" "$ICONSET/icon_512x512@2x.png"

iconutil -c icns "$ICONSET" -o AppIcon.icns
rm -rf "$(dirname "$ICONSET")"
echo "built AppIcon.icns ($(du -h AppIcon.icns | cut -f1))"
