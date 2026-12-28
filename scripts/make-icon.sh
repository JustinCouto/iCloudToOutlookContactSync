#!/bin/bash
# Regenerates Resources/AppIcon.icns and docs/icon.png from docs/icon.svg.
# Only needed after changing the icon artwork; the results are kept in the repository.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/render.swift" <<'SWIFT'
import AppKit
let arguments = CommandLine.arguments
guard arguments.count == 4, let image = NSImage(contentsOfFile: arguments[1]), let side = Int(arguments[3]),
      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[2]))
SWIFT

SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
  swift "$WORK/render.swift" docs/icon.svg "$SET/icon_${size}x${size}.png" "$size"
  swift "$WORK/render.swift" docs/icon.svg "$SET/icon_${size}x${size}@2x.png" "$((size * 2))"
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$SET/icon_256x256.png" docs/icon.png
echo "Wrote Resources/AppIcon.icns and docs/icon.png"
