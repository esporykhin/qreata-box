#!/usr/bin/env bash
set -euo pipefail

# Runs the real qreata-smoke recorder and samples host/process health. This is
# intentionally a shell harness (not production capture code): it can be used on
# a clean Apple Silicon machine without adding another capture session to Qreata.
# Usage: run-4k-soak.sh [seconds] [output-directory]

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PACKAGE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_DIR="$(cd "$PACKAGE_DIR/../../.." && pwd)"
DURATION="${1:-3600}"
OUT_DIR="${2:-$REPO_DIR/soak-reports/$(date +%Y%m%d-%H%M%S)-4k}"
SMOKE_BIN="${QREATA_SMOKE_BIN:-$PACKAGE_DIR/.build/debug/qreata-smoke}"
INTERVAL="${QREATA_SOAK_INTERVAL:-10}"
MIN_FREE_BYTES="${QREATA_SOAK_MIN_FREE_BYTES:-10737418240}"
LOG_FILE="$HOME/Library/Logs/Qreata/qreata.log"
SMOKE_PID=""
START_LOG_LINES=0

cleanup() {
  if [[ -n "$SMOKE_PID" ]] && kill -0 "$SMOKE_PID" 2>/dev/null; then
    kill "$SMOKE_PID" 2>/dev/null || true
    wait "$SMOKE_PID" 2>/dev/null || true
  fi
}
trap cleanup INT TERM EXIT

case "$DURATION" in
  ''|*[!0-9]*) echo "duration must be a whole number of seconds" >&2; exit 2 ;;
esac
if [[ ! -x "$SMOKE_BIN" ]]; then
  echo "qreata-smoke not found: $SMOKE_BIN" >&2
  echo "Build it first with: swift build --package-path apps/macos/QreataKit --product qreata-smoke" >&2
  exit 2
fi
mkdir -p "$OUT_DIR"

RUN_LOG="$OUT_DIR/recorder.log"
SAMPLES="$OUT_DIR/health.tsv"
REPORT="$OUT_DIR/report.md"
START_EPOCH="$(date +%s)"
if [[ -f "$LOG_FILE" ]]; then START_LOG_LINES="$(wc -l < "$LOG_FILE" | tr -d ' ')"; fi

printf 'epoch\telapsed_s\tprocess_rss_bytes\tdisk_free_bytes\tthermal\n' > "$SAMPLES"

disk_free() {
  df -k "$OUT_DIR" | awk 'NR==2 {print $4 * 1024; exit}'
}

thermal_state() {
  # pmset is available on macOS; output is deliberately reduced to a stable
  # scalar where possible. powermetrics is not used because it requires sudo.
  pmset -g therm 2>/dev/null | awk -F': ' '/CPU_Speed_Limit|GPU_Speed_Limit|Thermal_Level/ {gsub(/[[:space:]]+/, "", $2); printf "%s=%s;", $1, $2}' | sed 's/;$//'
}

initial_free="$(disk_free)"
if [[ "$initial_free" -lt "$MIN_FREE_BYTES" ]]; then
  echo "not enough free disk for a safe 4K soak: ${initial_free} bytes available, ${MIN_FREE_BYTES} required" >&2
  echo "Override only for a short diagnostic with QREATA_SOAK_MIN_FREE_BYTES=<bytes>." >&2
  exit 2
fi

sample_health() {
  local now elapsed rss free thermal
  now="$(date +%s)"
  elapsed=$((now - START_EPOCH))
  # The child can exit between kill -0 and ps; never let that normal race abort
  # the harness under `set -euo pipefail`.
  rss="$(ps -o rss= -p "$SMOKE_PID" 2>/dev/null || true)"
  rss="$(awk '{print ($1 + 0) * 1024}' <<< "${rss:-0}")"
  free="$(disk_free)"
  thermal="$(thermal_state)"
  printf '%s\t%s\t%s\t%s\t%s\n' "$now" "$elapsed" "${rss:-0}" "${free:-0}" "${thermal:-unknown}" >> "$SAMPLES"
}

echo "Starting ${DURATION}s 4K recording; report: $OUT_DIR"
"$SMOKE_BIN" record "$DURATION" --preset 4k --camera --mic > "$RUN_LOG" 2>&1 &
SMOKE_PID=$!

while kill -0 "$SMOKE_PID" 2>/dev/null; do
  sample_health
  sleep "$INTERVAL"
done
set +e
wait "$SMOKE_PID"
EXIT_CODE=$?
set -e
sample_health

PROJECT_PATH="$(sed -n 's/^Recording [^ ]* to //p' "$RUN_LOG" | tail -1)"
END_EPOCH="$(date +%s)"
ACTUAL_DURATION=$((END_EPOCH - START_EPOCH))

if [[ -f "$LOG_FILE" ]]; then
  tail -n +$((START_LOG_LINES + 1)) "$LOG_FILE" > "$OUT_DIR/runtime-qreata.log"
else
  : > "$OUT_DIR/runtime-qreata.log"
fi

max_rss="$(awk -F '\t' 'NR > 1 && $3 > max {max=$3} END {print max+0}' "$SAMPLES")"
min_disk="$(awk -F '\t' 'NR > 1 {if (!min || $4 < min) min=$4} END {print min+0}' "$SAMPLES")"
drop_lines="$(rg -i 'dropped|stall|restart|recovery|warning|failed' "$RUN_LOG" "$OUT_DIR/runtime-qreata.log" 2>/dev/null | wc -l | tr -d ' ' || true)"

CAPTURE_FAILURES="$(rg -i 'handleStreamDeathMidRecording|restart failed|end WARNING|stream.*stalled' "$RUN_LOG" "$OUT_DIR/runtime-qreata.log" 2>/dev/null | wc -l | tr -d ' ' || true)"

VALIDATE_CODE=2
SYNC_CODE=2
if [[ -n "$PROJECT_PATH" && -d "$PROJECT_PATH" ]]; then
  if "$SMOKE_BIN" validate "$PROJECT_PATH" > "$OUT_DIR/validate.log" 2>&1; then
    VALIDATE_CODE=0
  else
    VALIDATE_CODE=$?
  fi
  if "$SMOKE_BIN" sync-check "$PROJECT_PATH" > "$OUT_DIR/sync-check.log" 2>&1; then
    SYNC_CODE=0
  else
    SYNC_CODE=$?
  fi
fi
# Wall time includes permission prompts, startup and finalization. Accept only the
# actual recorded duration and dimensions reported from the saved manifest.
MEDIA_DURATION="$(awk '/^Manifest:/ {gsub(/s$/, "", $6); print $6}' "$RUN_LOG" | tail -1)"
MEDIA_DIMENSIONS="$(awk '/^Manifest:/ {print $2}' "$RUN_LOG" | tail -1)"
PROFILE_CODE=1
if awk -v duration="$MEDIA_DURATION" -v requested="$DURATION" -v dimensions="$MEDIA_DIMENSIONS" \
  'BEGIN {exit !(duration != "" && duration + 0.1 >= requested && dimensions ~ /^[0-9]+x2160$/)}'; then
  PROFILE_CODE=0
fi
FINAL_CODE=0
if [[ "$EXIT_CODE" -ne 0 || "$VALIDATE_CODE" -ne 0 || "$SYNC_CODE" -ne 0 || -z "$PROJECT_PATH" || "$PROFILE_CODE" -ne 0 || "$CAPTURE_FAILURES" -gt 0 ]]; then
  FINAL_CODE=1
fi

{
  echo "# 4K soak report"
  echo
  echo "- Started: $(date -r "$START_EPOCH" '+%Y-%m-%d %H:%M:%S %z')"
  echo "- Requested duration: ${DURATION}s"
  echo "- Observed wall duration: ${ACTUAL_DURATION}s"
  echo "- Recorded media duration: ${MEDIA_DURATION:-unknown}s"
  echo "- Recorded dimensions: ${MEDIA_DIMENSIONS:-unknown}"
  echo "- Recorder exit code: ${EXIT_CODE}"
  echo "- validate exit code: ${VALIDATE_CODE}"
  echo "- sync-check exit code: ${SYNC_CODE}"
  echo "- Project: ${PROJECT_PATH:-not detected}"
  echo "- Max recorder RSS: ${max_rss} bytes"
  echo "- Minimum free disk: ${min_disk} bytes"
  echo "- Diagnostic/recovery lines: ${drop_lines}"
  echo "- Capture failure/restart lines: ${CAPTURE_FAILURES}"
  echo
  echo "## Acceptance"
  if [[ "$FINAL_CODE" -eq 0 ]]; then
    echo "PASS: recorder completed the requested 4K run and project checks passed."
  else
    echo "FAIL: inspect recorder.log and health.tsv."
  fi
  echo
  echo "## Artifacts"
  echo "- recorder.log"
  echo "- health.tsv (RSS, free disk, thermal snapshots every ${INTERVAL}s)"
  echo "- project package: ${PROJECT_PATH:-not detected}"
} > "$REPORT"

if [[ -n "$PROJECT_PATH" && -d "$PROJECT_PATH" ]]; then
  echo "- validate: $([[ "$VALIDATE_CODE" -eq 0 ]] && echo PASS || echo FAIL; ) (see validate.log)" >> "$REPORT"
  echo "- sync-check: $([[ "$SYNC_CODE" -eq 0 ]] && echo PASS || echo FAIL; ) (see sync-check.log)" >> "$REPORT"
fi

echo "Finished: $REPORT"
cat "$REPORT"
exit "$FINAL_CODE"
