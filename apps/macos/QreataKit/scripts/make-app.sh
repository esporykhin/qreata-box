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
    <string>ru.qreata.studio</string>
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
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Qreata расшифровывает дорожку микрофона в текст с таймкодами, полностью на устройстве.</string>
</dict>
</plist>
PLIST

# Prefer the stable local "Qreata Dev" identity: TCC permissions are keyed to the
# code signature, so ad-hoc signing (new random identity every build) makes macOS
# re-ask for Screen Recording/Camera/Mic after every rebuild. Fallback: ad-hoc.
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Qreata Dev"'; then
    codesign --force --deep -s "Qreata Dev" "$APP_DIR"
else
    echo "warning: 'Qreata Dev' identity not found — ad-hoc signing (TCC prompts will repeat)" >&2
    codesign --force --deep -s - "$APP_DIR"
fi

echo "$(cd "$APP_DIR" && pwd)"
