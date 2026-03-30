# VPS Docker Deployment

This deployment path is the default baseline for Linux VPS hosting of `qreata-box`.

## What runs

- `proxy` — single public reverse proxy for the app and `/api`
- `web` — Next.js product UI
- `api` — box backend, auth, uploads, video library, AI, transcript/chapter orchestration
- `stt` — bundled local CPU-friendly `faster-whisper` service

Persistent data is stored in Docker volumes:

- `qreata_box_api_data` — uploaded videos, runtime state, rendered outputs
- `qreata_box_stt_models` — downloaded STT models

## Requirements

- Docker
- Docker Compose v2
- enough disk for uploaded videos and STT model cache
- an OpenAI-compatible LLM provider key if AI document/scenario generation is needed

## Setup

1. Copy the env template:

```bash
cp deploy/docker/.env.example deploy/docker/.env
```

2. Edit `deploy/docker/.env` and set:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_LLM_BASE_URL`
- `QREATA_BOX_LLM_API_KEY`

For OpenRouter, use:

- `QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1`

For a single-domain VPS setup, use:

- `QREATA_BOX_APP_URL=https://your-domain.com`
- `QREATA_BOX_API_URL=https://your-domain.com/api`
- `NEXT_PUBLIC_BOX_API_URL=https://your-domain.com/api`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS=https://your-domain.com`
- `QREATA_BOX_PROXY_SERVER_NAME=your-domain.com`

For HTTPS, terminate TLS either:

- in an external load balancer / Cloudflare tunnel / managed ingress
- or by extending the `proxy` service with mounted certificates and an HTTPS server block

3. Build and start the stack:

```bash
docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml up -d --build
```

4. Check service health:

```bash
docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml ps
curl http://127.0.0.1/healthz
curl http://127.0.0.1:4000/healthz
curl http://127.0.0.1:8080/healthz
```

5. Open the product:

- `http://<your-host>/auth`

6. Run the product smoke check:

```bash
./deploy/docker/run-smoke.sh
```

## Notes

- The `proxy` service exposes the product on a single public port and routes `/api` to the backend.
- The `api` image includes `ffmpeg`, so upload normalization to `mp4`, timeline save flows, and render foundation work inside the container.
- The `stt` service runs locally inside the stack and does not require a third-party speech API.
- The first STT start may take longer because the model is downloaded into `qreata_box_stt_models`.
- The bundled proxy baseline is HTTP-first; for production internet exposure, add TLS termination.
- To stop the stack:

```bash
docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml down
```
