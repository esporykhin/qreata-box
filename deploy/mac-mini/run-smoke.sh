#!/bin/zsh
set -euo pipefail

ROOT_DIR="${QREATA_BOX_ROOT_DIR:-$HOME/qreata-box}"
ENV_FILE="${QREATA_BOX_ENV_FILE:-$ROOT_DIR/deploy/mac-mini/qreata-box.env}"

cd "$ROOT_DIR"

if [ -f "$ENV_FILE" ]; then
  set -a
  source "$ENV_FILE"
  set +a
fi

export QREATA_BOX_SMOKE_API_URL="${QREATA_BOX_API_URL:-http://127.0.0.1:4000}"

exec npm run smoke:user-flow
