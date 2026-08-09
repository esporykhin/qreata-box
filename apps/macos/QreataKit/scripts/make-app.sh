#!/bin/bash
# Builds QreataApp and assembles dist/Qreata.app.
# Usage: ./scripts/make-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
case "$CONFIG" in
    debug) BUILD_FLAGS=() ;;
    release) BUILD_FLAGS=(-c release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 1 ;;
esac

swift build --product QreataApp "${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}"
BIN_PATH="$(swift build --product QreataApp "${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}" --show-bin-path)"

APP_DIR="dist/Qreata.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$BIN_PATH/QreataApp" "$MACOS_DIR/Qreata"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>ru.qreata.desktop</string>
    <key>CFBundleName</key>
    <string>Qreata</string>
    <key>CFBundleExecutable</key>
    <string>Qreata</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSCameraUsageDescription</key>
    <string>Qreata записывает видео с камеры для кружочка автора поверх экрана.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Qreata записывает звук с микрофона для дорожки голоса в видео.</string>
    <key>NSScreenCaptureDescription</key>
    <string>Qreata записывает содержимое экрана для создания видео.</string>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP_DIR"

echo "$(cd "$APP_DIR" && pwd)"
