#!/bin/zsh
set -euo pipefail

ROOT_DIR="${QREATA_BOX_ROOT_DIR:-$HOME/qreata-box}"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"

mkdir -p "$LAUNCH_AGENTS_DIR"

cp "$ROOT_DIR/deploy/mac-mini/com.qreata.box.api.plist" "$LAUNCH_AGENTS_DIR/com.qreata.box.api.plist"
cp "$ROOT_DIR/deploy/mac-mini/com.qreata.box.web.plist" "$LAUNCH_AGENTS_DIR/com.qreata.box.web.plist"

launchctl unload "$LAUNCH_AGENTS_DIR/com.qreata.box.api.plist" >/dev/null 2>&1 || true
launchctl unload "$LAUNCH_AGENTS_DIR/com.qreata.box.web.plist" >/dev/null 2>&1 || true

launchctl load "$LAUNCH_AGENTS_DIR/com.qreata.box.api.plist"
launchctl load "$LAUNCH_AGENTS_DIR/com.qreata.box.web.plist"

echo "launchd services installed:"
echo "  com.qreata.box.api"
echo "  com.qreata.box.web"
