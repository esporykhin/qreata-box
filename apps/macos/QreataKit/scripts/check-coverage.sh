#!/bin/bash
# Fails if EditModel line coverage < 95%
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --enable-code-coverage > /dev/null 2>&1
BIN=$(swift build --show-bin-path)
PROF="$BIN/codecov/default.profdata"
XCTEST=$(find "$BIN" -name '*.xctest' | head -1)
COV=$(xcrun llvm-cov report "$XCTEST/Contents/MacOS/"* -instr-profile "$PROF" \
      -ignore-filename-regex 'Tests|.build|Views|App.swift|Live|qreata-smoke|DisplayInfo|PlayerController|FileLog' | awk '/^TOTAL/ {gsub("%","",$10); print $10}')
echo "EditModel line coverage: ${COV}%"
awk -v c="$COV" 'BEGIN { exit (c < 95) ? 1 : 0 }'
