#!/bin/bash
# Fails if EditModel line coverage < 95%
# NOTE: the -ignore-filename-regex above excludes Views/App.swift/Live/etc. but still
# sweeps in more than the "EditModel" pure-type surface (e.g. other model/controller
# files), so this gate has never measured EditModel alone. Known pre-existing gap vs.
# the 95% target; effective baseline going into the 2026-08-20 editor redesign wave
# was ~88.45%, improved by that wave to ~89.08% (still short of the gate — do not chase).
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
