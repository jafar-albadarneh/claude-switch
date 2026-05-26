#!/usr/bin/env bash
# Generate Resources/AppIcon.icns from the brand gradient + switch glyph.
#
# Strategy: render a 1024x1024 PNG via a one-off Swift program (so the icon
# matches the in-app AppIcon.make() exactly), then use sips + iconutil to
# produce the .icns bundle Finder/Dock will pick up.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/gen.swift" <<'SWIFT'
import AppKit

// Touching NSApplication.shared from a CLI swift script wires up the AppKit
// graphics context machinery; without it, NSImage rendering quietly fails.
_ = NSApplication.shared

let width = 1024, height = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 32) else {
    FileHandle.standardError.write("failed to allocate bitmap\n".data(using: .utf8)!)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let size = CGFloat(width)
let inset: CGFloat = 64
let rect = NSRect(x: inset, y: inset, width: size - 2*inset, height: size - 2*inset)

NSGraphicsContext.current?.saveGraphicsState()
NSBezierPath(roundedRect: rect, xRadius: 220, yRadius: 220).addClip()

func color(_ hex: String) -> NSColor {
    var s = hex; if s.hasPrefix("#") { s.removeFirst() }
    let v = UInt64(s, radix: 16) ?? 0
    return NSColor(calibratedRed: CGFloat((v >> 16) & 0xFF)/255,
                   green: CGFloat((v >> 8) & 0xFF)/255,
                   blue: CGFloat(v & 0xFF)/255, alpha: 1)
}
let bg = NSGradient(starting: color("#5B7CFA"), ending: color("#7B61FF"))!
bg.draw(in: rect, angle: 135)
NSGraphicsContext.current?.restoreGraphicsState()

let cfg = NSImage.SymbolConfiguration(pointSize: 520, weight: .bold)
    .applying(.init(paletteColors: [NSColor.white]))
if let sym = NSImage(systemSymbolName: "arrow.left.arrow.right",
                     accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let r = NSRect(x: (size - sym.size.width) / 2,
                   y: (size - sym.size.height) / 2,
                   width: sym.size.width,
                   height: sym.size.height)
    sym.draw(in: r)
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to serialize PNG\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT

echo "==> Rendering 1024x1024 base PNG via swift"
swift "$TMP/gen.swift" "$TMP/icon_1024.png"

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
echo "==> Resizing to the .icns set sizes"
for spec in \
    "16     icon_16x16.png" \
    "32     icon_16x16@2x.png" \
    "32     icon_32x32.png" \
    "64     icon_32x32@2x.png" \
    "128    icon_128x128.png" \
    "256    icon_128x128@2x.png" \
    "256    icon_256x256.png" \
    "512    icon_256x256@2x.png" \
    "512    icon_512x512.png" \
    "1024   icon_512x512@2x.png" ; do
    set -- $spec
    size="$1"; name="$2"
    sips -z "$size" "$size" "$TMP/icon_1024.png" --out "$ICONSET/$name" >/dev/null
done

echo "==> iconutil -c icns"
iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
echo "==> Wrote $ROOT/Resources/AppIcon.icns ($(stat -f%z "$ROOT/Resources/AppIcon.icns") bytes)"
