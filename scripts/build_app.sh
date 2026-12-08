#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="${1:-release}"
APP_DIR="$ROOT_DIR/dist/Lyrica.app"

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache
if [[ -z "${SDKROOT:-}" && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

echo "Building Lyrica ($CONFIGURATION)..."
swift build --disable-sandbox -c "$CONFIGURATION"

BIN_DIR="$(swift build --disable-sandbox -c "$CONFIGURATION" --show-bin-path)"
BIN_PATH="$BIN_DIR/Lyrica"

if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources/Extensions"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Lyrica"
cp "$ROOT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
printf "APPL????" > "$APP_DIR/Contents/PkgInfo"
cp -R "$ROOT_DIR/Extensions/ytmusic-bridge" "$APP_DIR/Contents/Resources/Extensions/"

# Generate native multi-resolution AppIcon.icns directly in Swift (no /var/folders temp issues)
swift - "$APP_DIR/Contents/Resources/AppIcon.icns" <<'SWIFT'
import AppKit
import Foundation

func renderIconPNG(pixels: Int) -> Data? {
    let img = NSImage(size: NSSize(width: pixels, height: pixels), flipped: false) { _ in
        let s = CGFloat(pixels)
        let inset = s * 0.078
        let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.195, yRadius: s * 0.195)
        let grad = NSGradient(colors: [
            NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.22, alpha: 1.0),
            NSColor(calibratedRed: 0.18, green: 0.13, blue: 0.30, alpha: 1.0),
            NSColor(calibratedRed: 0.07, green: 0.22, blue: 0.32, alpha: 1.0)
        ])!
        grad.draw(in: path, angle: -45)
        NSColor.white.withAlphaComponent(0.24).setStroke()
        path.lineWidth = max(1, s * 0.008)
        path.stroke()

        let barW = s * 0.051
        let heights: [CGFloat] = [0.175, 0.332, 0.450, 0.283, 0.166].map { $0 * s }
        let spacing = s * 0.045
        let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * spacing
        let startX = (s - totalW) / 2.0
        NSColor.white.withAlphaComponent(0.92).setFill()
        for (i, h) in heights.enumerated() {
            let x = startX + CGFloat(i) * (barW + spacing)
            let y = (s - h) / 2.0
            NSBezierPath(
                roundedRect: NSRect(x: x, y: y, width: barW, height: h),
                xRadius: barW / 2,
                yRadius: barW / 2
            ).fill()
        }
        return true
    }
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return nil }
    return rep.representation(using: .png, properties: [:])
}

let chunks: [(String, Int)] = [
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (type, px) in chunks {
    if let png = renderIconPNG(pixels: px) {
        var tag = Data(type.utf8)
        var len = UInt32(8 + png.count).bigEndian
        body.append(tag)
        body.append(Data(bytes: &len, count: 4))
        body.append(png)
    }
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT

xattr -cr "$APP_DIR" 2>/dev/null || true
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

echo "Built $APP_DIR"
