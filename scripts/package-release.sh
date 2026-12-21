#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT/dist"
BUILD_DIR="$ROOT/build"

VERSION="${AGENT_PULSE_VERSION:-}"
if [ -z "$VERSION" ]; then
  VERSION="$(sed -nE 's/.*public static let version = "([^"]+)".*/\1/p' "$ROOT/Sources/AgentPulseCore/Models.swift" | head -n 1)"
fi
VERSION="${VERSION:-0.9.0}"
BUILD_ARCH="${BUILD_ARCH:-universal}"
ARCH_TAG="macos-${BUILD_ARCH}"

echo "==> Packaging AgentPulse v${VERSION} (${ARCH_TAG})..."
AGENT_PULSE_VERSION="$VERSION" BUILD_ARCH="$BUILD_ARCH" bash "$ROOT/scripts/build-app.sh"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

ZIP_NAME="AgentPulse-v${VERSION}-${ARCH_TAG}.zip"
DMG_NAME="AgentPulse-v${VERSION}-${ARCH_TAG}.dmg"
STAGE_ZIP="$BUILD_DIR/release-zip-stage"
STAGE_DMG="$BUILD_DIR/release-dmg-stage"
rm -rf "$STAGE_ZIP" "$STAGE_DMG"
mkdir -p "$STAGE_ZIP" "$STAGE_DMG"

cp -R "$BUILD_DIR/AgentPulse.app" "$STAGE_ZIP/AgentPulse.app"
cp "$BUILD_DIR/agent-pulse" "$STAGE_ZIP/agent-pulse"
chmod +x "$STAGE_ZIP/agent-pulse"

cat > "$STAGE_ZIP/README-INSTALL.txt" <<EOF
AgentPulse v${VERSION} (${ARCH_TAG})

1. Move AgentPulse.app to /Applications/
2. (Optional CLI) Install agent-pulse:
   mkdir -p ~/.local/bin && cp ./agent-pulse ~/.local/bin/agent-pulse && chmod +x ~/.local/bin/agent-pulse
3. First launch (ad-hoc signed open-source build):
   If macOS Gatekeeper blocks the downloaded app, clear the quarantine flag once:
   xattr -cr /Applications/AgentPulse.app
   Then open /Applications/AgentPulse.app normally.

Project: https://github.com/dff652/agent-pulse
EOF

echo "==> Creating $ZIP_NAME..."
(cd "$STAGE_ZIP" && ditto -c -k --sequesterRsrc . "$DIST_DIR/$ZIP_NAME")

echo "==> Creating $DMG_NAME..."
cp -R "$BUILD_DIR/AgentPulse.app" "$STAGE_DMG/AgentPulse.app"
ln -s /Applications "$STAGE_DMG/Applications"
cp "$STAGE_ZIP/README-INSTALL.txt" "$STAGE_DMG/安装说明.txt"
hdiutil create \
  -volname "AgentPulse v${VERSION}" \
  -srcfolder "$STAGE_DMG" \
  -ov \
  -format UDZO \
  "$DIST_DIR/$DMG_NAME" >/dev/null

echo "==> Generating SHA256SUMS.txt..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)

rm -rf "$STAGE_ZIP" "$STAGE_DMG"
echo "==> Release artifacts ready in $DIST_DIR:"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
