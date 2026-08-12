#!/bin/bash
# Populates gitignored Vendor/Models/ with the WhisperKit `base` CoreML model + its
# tokenizer, so `make-app.sh` can bundle them into Qreata.app for fully offline
# transcription (see Sources/Transcription/WhisperKitEngineLive.swift + ModelLocation.swift).
#
# Two sources, in order:
#   1. Local WhisperKit download cache (if this Mac already ran the app/qreata-smoke and
#      downloaded the model once): ~/Library/Application Support/Qreata/Models
#   2. Otherwise, clone the two HuggingFace repos directly (requires git + git-lfs).
#
# Usage: ./scripts/fetch-model.sh [model]   (default: base)
set -euo pipefail
cd "$(dirname "$0")/.."

MODEL="${1:-base}"
CACHE_ROOT="$HOME/Library/Application Support/Qreata/Models/models"
CACHE_COREML="$CACHE_ROOT/argmaxinc/whisperkit-coreml/openai_whisper-$MODEL"
CACHE_TOKENIZER="$CACHE_ROOT/openai/whisper-$MODEL"

VENDOR_DIR="Vendor/Models"
DEST_COREML="$VENDOR_DIR/whisperkit-coreml/openai_whisper-$MODEL"
DEST_TOKENIZER="$VENDOR_DIR/tokenizer/openai/whisper-$MODEL"

if [ -d "$DEST_COREML" ] && [ -d "$DEST_TOKENIZER" ]; then
    echo "Vendor/Models already has '$MODEL' — remove $VENDOR_DIR to re-fetch. Skipping."
    exit 0
fi

mkdir -p "$VENDOR_DIR/whisperkit-coreml" "$VENDOR_DIR/tokenizer/openai"

copy_from_cache() {
    echo "Found local WhisperKit cache — copying '$MODEL' into $VENDOR_DIR"
    # Exclude WhisperKit's own HubApi ".cache" bookkeeping dir (etag/lock files) — not
    # needed at runtime, only meaningful to the downloader.
    rsync -a --exclude='.cache' "$CACHE_COREML/" "$DEST_COREML/"
    rsync -a --exclude='.cache' "$CACHE_TOKENIZER/" "$DEST_TOKENIZER/"
}

clone_from_huggingface() {
    echo "No local cache found — cloning '$MODEL' from HuggingFace (requires git-lfs)"
    if ! command -v git-lfs >/dev/null 2>&1; then
        echo "error: git-lfs is required to fetch model weights from HuggingFace." >&2
        echo "       Install it (e.g. 'brew install git-lfs') or, on a Mac that has already" >&2
        echo "       run Qreata/qreata-smoke once, this script will use that local cache instead." >&2
        exit 1
    fi

    local tmp
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN

    GIT_LFS_SKIP_SMUDGE=1 git clone --depth 1 --filter=blob:none --sparse \
        https://huggingface.co/argmaxinc/whisperkit-coreml "$tmp/whisperkit-coreml"
    (cd "$tmp/whisperkit-coreml" && git sparse-checkout set "openai_whisper-$MODEL" && git lfs pull -I "openai_whisper-$MODEL")
    cp -R "$tmp/whisperkit-coreml/openai_whisper-$MODEL" "$DEST_COREML"

    GIT_LFS_SKIP_SMUDGE=1 git clone --depth 1 https://huggingface.co/openai/whisper-base "$tmp/whisper-base"
    (cd "$tmp/whisper-base" && git lfs pull)
    mkdir -p "$(dirname "$DEST_TOKENIZER")"
    cp -R "$tmp/whisper-base" "$DEST_TOKENIZER"
    rm -rf "$DEST_TOKENIZER/.git" "$DEST_TOKENIZER/.cache"
}

if [ -d "$CACHE_COREML" ] && [ -d "$CACHE_TOKENIZER" ]; then
    copy_from_cache
else
    clone_from_huggingface
fi

rm -f "$DEST_COREML/.cache" "$DEST_TOKENIZER/.cache" 2>/dev/null || true
echo "Vendor/Models/$MODEL ready:"
du -sh "$DEST_COREML" "$DEST_TOKENIZER"
