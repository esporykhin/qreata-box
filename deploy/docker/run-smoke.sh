#!/bin/sh
set -eu

ROOT_DIR="${QREATA_BOX_ROOT_DIR:-$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)}"
ENV_FILE="${QREATA_BOX_ENV_FILE:-$ROOT_DIR/deploy/docker/.env}"
COMPOSE_FILE="${QREATA_BOX_COMPOSE_FILE:-$ROOT_DIR/deploy/docker/docker-compose.yml}"

cd "$ROOT_DIR"

if [ -f "$ENV_FILE" ]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" exec -T \
  -e QREATA_BOX_SMOKE_API_URL="http://127.0.0.1:4000" \
  api \
  node /app/scripts/smoke-user-flow.mjs
