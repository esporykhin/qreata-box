#!/bin/bash
# Builds QreataApp and assembles dist/Qreata.app.
# Usage: ./scripts/make-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
APP_VERSION="${QREATA_VERSION:-0.1.0}"
APP_BUILD="${QREATA_BUILD_NUMBER:-1}"
SPARKLE_PUBLIC_KEY="${QREATA_SPARKLE_PUBLIC_KEY:-}"
SPARKLE_FEED_URL="${QREATA_SPARKLE_FEED_URL:-https://pub-a0507e01b9a4408495567fd15bf1bf6a.r2.dev/appcast.xml}"
case "$CONFIG" in
    debug) BUILD_FLAGS=() ;;
    release) BUILD_FLAGS=(-c release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 1 ;;
esac

swift build --product QreataApp "${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}"
BIN_PATH="$(swift build --product QreataApp "${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}" --show-bin-path)"

APP_DIR="${QREATA_APP_OUTPUT:-dist/Qreata.app}"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

# Google Drive is Qreata's own app-level integration, not something the user configures —
# see docs/macos-google-drive-setup.md. These bake the single OAuth client's Client
# ID/Secret into Info.plist at build time; empty string (unset env var) ships the feature
# disabled, same as before this script read from the environment.
GOOGLE_CLIENT_ID="${QREATA_GOOGLE_CLIENT_ID:-}"
GOOGLE_CLIENT_SECRET="${QREATA_GOOGLE_CLIENT_SECRET:-}"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$BIN_PATH/QreataApp" "$MACOS_DIR/Qreata"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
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
    <key>CFBundleIconFile</key>
    <string>Qreata</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>ru</string>
    </array>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$APP_BUILD</string>
    <key>SUFeedURL</key>
    <string>$SPARKLE_FEED_URL</string>
    <key>SUPublicEDKey</key>
    <string>$SPARKLE_PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSCameraUsageDescription</key>
    <string>Qreata записывает видео с камеры для кружочка автора поверх экрана.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Qreata записывает звук с микрофона для дорожки голоса в видео.</string>
    <key>NSScreenCaptureDescription</key>
    <string>Qreata записывает содержимое экрана для создания видео.</string>
    <key>QreataGoogleClientID</key>
    <string>$GOOGLE_CLIENT_ID</string>
    <key>QreataGoogleClientSecret</key>
    <string>$GOOGLE_CLIENT_SECRET</string>
</dict>
</plist>
PLIST

# Bundle the WhisperKit model + tokenizer for fully offline transcription (see
# Sources/Transcription/ModelLocation.swift). Vendor/Models/ is gitignored and populated
# by `scripts/fetch-model.sh` — run that once before packaging a distributable build.
RESOURCES_DIR="$CONTENTS_DIR/Resources"
mkdir -p "$RESOURCES_DIR"
cp "Resources/Qreata.icns" "$RESOURCES_DIR/Qreata.icns"

# SwiftPM keeps QreataApp's localized strings in a generated resource bundle.
# The hand-built .app must carry that bundle inside the signed app resources.
RESOURCE_BUNDLE="$BIN_PATH/QreataKit_QreataApp.bundle"
if [ ! -d "$RESOURCE_BUNDLE" ]; then
    echo "error: SwiftPM resource bundle not found: $RESOURCE_BUNDLE" >&2
    exit 1
fi
PACKAGED_RESOURCE_BUNDLE="$RESOURCES_DIR/QreataKit_QreataApp.bundle"
cp -R "$RESOURCE_BUNDLE" "$PACKAGED_RESOURCE_BUNDLE"

# Sparkle is a dynamic SwiftPM binary framework. The hand-assembled application bundle
# must carry it next to the executable for both launch-time loading and its updater helpers.
SPARKLE_FRAMEWORK="$(find "$BIN_PATH" -type d -name Sparkle.framework -print -quit)"
if [ -z "$SPARKLE_FRAMEWORK" ]; then
    echo "error: Sparkle.framework not found under $BIN_PATH" >&2
    exit 1
fi
mkdir -p "$CONTENTS_DIR/Frameworks"
cp -R "$SPARKLE_FRAMEWORK" "$CONTENTS_DIR/Frameworks/Sparkle.framework"

# Usage descriptions belong to the main application bundle, so AppKit/macOS
# can localize permission prompts before SwiftPM resources are loaded.
for locale in en ru; do
    locale_dir="$RESOURCES_DIR/${locale}.lproj"
    source_strings="Sources/QreataApp/Resources/${locale}.lproj/InfoPlist.strings"
    if [ ! -f "$source_strings" ]; then
        echo "error: missing main-bundle localization: $source_strings" >&2
        exit 1
    fi
    mkdir -p "$locale_dir"
    cp "$source_strings" "$locale_dir/InfoPlist.strings"
done

for locale in en ru; do
    packaged_strings="$RESOURCES_DIR/${locale}.lproj/InfoPlist.strings"
    if [ ! -s "$packaged_strings" ]; then
        echo "error: packaged localization is missing or empty: $packaged_strings" >&2
        exit 1
    fi
done
for locale in en ru; do
    packaged_strings="$PACKAGED_RESOURCE_BUNDLE/${locale}.lproj/Localizable.strings"
    if [ ! -s "$packaged_strings" ]; then
        echo "error: packaged SwiftPM localization is missing or empty: $packaged_strings" >&2
        exit 1
    fi
done

if [ -d "Vendor/Models" ]; then
    mkdir -p "$RESOURCES_DIR/Models"
    cp -R "Vendor/Models/." "$RESOURCES_DIR/Models/"
    echo "Bundled model: $(du -sh "$RESOURCES_DIR/Models" | cut -f1)"
else
    echo "warning: Vendor/Models not found — Qreata.app will fall back to downloading the" >&2
    echo "         transcription model on first use. Run './scripts/fetch-model.sh' first" >&2
    echo "         to ship a fully offline build." >&2
fi

# Prefer the stable local "Qreata Dev" identity: TCC permissions are keyed to the
# code signature, so ad-hoc signing (new random identity every build) makes macOS
# re-ask for Screen Recording/Camera/Mic after every rebuild. Fallback: ad-hoc.
if [ -n "${QREATA_SIGNING_IDENTITY:-}" ]; then
    codesign --force --deep --options runtime --timestamp -s "$QREATA_SIGNING_IDENTITY" "$APP_DIR"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"Qreata Dev"'; then
    codesign --force --deep -s "Qreata Dev" "$APP_DIR"
else
    echo "warning: 'Qreata Dev' identity not found — ad-hoc signing (TCC prompts will repeat)" >&2
    codesign --force --deep -s - "$APP_DIR"
fi

echo "$(cd "$APP_DIR" && pwd)"
