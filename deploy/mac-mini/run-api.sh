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

mkdir -p "${QREATA_BOX_DATA_DIR:-$HOME/qreata-box-data}"

exec npm run start:api
