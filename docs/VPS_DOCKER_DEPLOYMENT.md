# VPS Docker Deployment

This is the standard way to run `qreata-box` on a Linux VPS.

## What Runs

- `proxy` - one public reverse proxy for the app and `/api`
- `web` - Next.js product UI
- `api` - box backend, auth, uploads, video library, AI, and transcript/chapter orchestration
- `worker` - durable background worker for render/transcript/chapter jobs
- `stt` - built-in local CPU-friendly `faster-whisper` service

Persistent data is stored in Docker volumes:

- `qreata_box_api_data` - uploaded videos, runtime state, and rendered outputs
- `qreata_box_stt_models` - downloaded STT models

## Requirements

- Docker
- Docker Compose v2
- enough disk space for videos and the STT model cache
- an OpenAI-compatible LLM provider key if you want AI document or scenario generation

## Setup

1. Create the env file:

```bash
npm run box:env:init
```

2. Open `deploy/docker/.env`.

Minimum useful change:

- set `QREATA_BOX_LLM_API_KEY` if you want AI features

Optional production settings:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_LLM_BASE_URL`

For OpenRouter:

- `QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1`

For a single-domain VPS setup:

- `QREATA_BOX_APP_URL=https://your-domain.com`
- `QREATA_BOX_API_URL=https://your-domain.com/api`
- `NEXT_PUBLIC_BOX_API_URL=https://your-domain.com/api`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS=https://your-domain.com`
- `QREATA_BOX_PROXY_SERVER_NAME=your-domain.com`

For HTTPS, terminate TLS:

- in an external load balancer, Cloudflare tunnel, or managed ingress;
- or by extending the `proxy` service with mounted certificates and an HTTPS server block.

3. Build and start the stack:

```bash
npm run box:up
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

6. Run the smoke check:

```bash
./deploy/docker/run-smoke.sh
```

## Notes

- the `proxy` service publishes the product on one public port and routes `/api` to the backend;
- the `api` image already includes `ffmpeg`, so upload normalization to `mp4`, timeline save flows, and baseline render work inside the container;
- the `stt` service runs locally inside the stack and does not require a third-party speech API;
- the first STT start may take longer because the model is downloaded into `qreata_box_stt_models`;
- the built-in proxy setup is HTTP-first, so add TLS termination for public internet access;
- to stop the stack:

```bash
npm run box:down
```
