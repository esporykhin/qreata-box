#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${QREATA_VERSION:?QREATA_VERSION is required}"
BUILD_NUMBER="${QREATA_BUILD_NUMBER:?QREATA_BUILD_NUMBER is required}"
OUTPUT_DIR="${QREATA_RELEASE_DIR:-dist/release}"
DMG_NAME="Qreata-${VERSION}.dmg"

rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

./scripts/make-app.sh release

hdiutil create \
    -volname "Qreata" \
    -srcfolder "dist/Qreata.app" \
    -ov \
    -format UDZO \
    "$OUTPUT_DIR/$DMG_NAME"

if [ -n "${QREATA_SIGNING_IDENTITY:-}" ]; then
    codesign --force --timestamp -s "$QREATA_SIGNING_IDENTITY" "$OUTPUT_DIR/$DMG_NAME"
fi

if [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then
    xcrun notarytool submit "$OUTPUT_DIR/$DMG_NAME" \
        --apple-id "$APPLE_ID" \
        --password "$APPLE_APP_PASSWORD" \
        --team-id "$APPLE_TEAM_ID" \
        --wait
    xcrun stapler staple "$OUTPUT_DIR/$DMG_NAME"
fi

cp "$OUTPUT_DIR/$DMG_NAME" "$OUTPUT_DIR/Qreata.dmg"
shasum -a 256 "$OUTPUT_DIR/$DMG_NAME" > "$OUTPUT_DIR/SHA256SUMS.txt"

DOWNLOAD_BASE="${QREATA_DOWNLOAD_BASE:-https://pub-a0507e01b9a4408495567fd15bf1bf6a.r2.dev/releases}"
DOWNLOAD_URL="$DOWNLOAD_BASE/$DMG_NAME"
FILE_SIZE="$(stat -f%z "$OUTPUT_DIR/$DMG_NAME")"
PUB_DATE="$(LC_ALL=C date -R)"
SIGNATURE="$(openssl pkeyutl -keyform DER -sign -inkey "${SPARKLE_PRIVATE_KEY_FILE:?SPARKLE_PRIVATE_KEY_FILE is required}" -rawin -in "$OUTPUT_DIR/$DMG_NAME" | openssl base64 -A)"

cat > "$OUTPUT_DIR/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Qreata updates</title>
    <link>https://qreata.cc</link>
    <description>Stable Qreata releases for macOS</description>
    <language>en</language>
    <item>
      <title>Qreata ${VERSION}</title>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:version>${BUILD_NUMBER}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="${DOWNLOAD_URL}" length="${FILE_SIZE}" type="application/octet-stream" sparkle:edSignature="${SIGNATURE}" />
    </item>
  </channel>
</rss>
XML

echo "$OUTPUT_DIR/$DMG_NAME"
