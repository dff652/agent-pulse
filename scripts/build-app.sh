#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_BUNDLE="$BUILD_DIR/AgentPulse.app"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
BUILD_ARCH="${BUILD_ARCH:-native}"
VERSION="${AGENT_PULSE_VERSION:-}"
if [ -z "$VERSION" ]; then
  VERSION="$(sed -nE 's/.*public static let version = "([^"]+)".*/\1/p' "$ROOT/Sources/AgentPulseCore/Models.swift" | head -n 1)"
fi
VERSION="${VERSION:-0.10.0}"

cd "$ROOT"

echo "[1/4] Building Swift release targets (arch=$BUILD_ARCH, version=$VERSION)..."
case "$BUILD_ARCH" in
  universal)
    swift build -c release --arch arm64 --arch x86_64
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
    ;;
  arm64|x86_64)
    swift build -c release --arch "$BUILD_ARCH"
    BIN_DIR="$(swift build -c release --arch "$BUILD_ARCH" --show-bin-path)"
    ;;
  *)
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
    ;;
esac
mkdir -p "$BUILD_DIR"

echo "[2/4] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_DIR/AgentPulseApp" "$APP_BUNDLE/Contents/MacOS/AgentPulseApp"
cp "$BIN_DIR/agent-pulse" "$BUILD_DIR/agent-pulse"
cp "$ROOT/Sources/AgentPulseApp/Resources/dashboard.html" "$APP_BUNDLE/Contents/Resources/dashboard.html"
if [ -f "$ROOT/CHANGELOG.md" ]; then
  cp "$ROOT/CHANGELOG.md" "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"
fi

# Generate clean vector-rendered macOS app icon (.icns) using Swift CoreGraphics + iconutil
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
swift - "$ICONSET" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]

for (px, name) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.06
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.22, yRadius: s * 0.22)
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.18, alpha: 1),
        NSColor(calibratedRed: 0.14, green: 0.36, blue: 0.88, alpha: 1),
        NSColor(calibratedRed: 0.48, green: 0.23, blue: 0.92, alpha: 1),
    ])!
    grad.draw(in: bgPath, angle: -45)

    // Crisp pulse waveform polyline
    let wave = NSBezierPath()
    wave.lineWidth = max(1.5, s * 0.065)
    wave.lineCapStyle = .round
    wave.lineJoinStyle = .round
    let pts: [(CGFloat, CGFloat)] = [
        (0.18, 0.50), (0.33, 0.50), (0.41, 0.27),
        (0.51, 0.76), (0.61, 0.36), (0.69, 0.50), (0.82, 0.50),
    ]
    for (idx, p) in pts.enumerated() {
        let pt = NSPoint(x: s * p.0, y: s * p.1)
        if idx == 0 { wave.move(to: pt) } else { wave.line(to: pt) }
    }
    NSColor(calibratedRed: 0.35, green: 0.94, blue: 0.78, alpha: 1).setStroke()
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }
}
SWIFT
iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>AgentPulse</string>
  <key>CFBundleExecutable</key>
  <string>AgentPulseApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>io.agentpulse.desktop</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>AgentPulse</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "[3/4] Code-signing ($CODESIGN_IDENTITY)..."
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"
codesign --force --sign "$CODESIGN_IDENTITY" "$BUILD_DIR/agent-pulse"

echo "[4/4] Done:"
echo "  App : $APP_BUNDLE"
echo "  CLI : $BUILD_DIR/agent-pulse"
