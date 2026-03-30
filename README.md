# qreata-box

Self-hosted Qreata platform with UX parity to the current SaaS product and a backend architecture suitable for on-prem deployments.

## Goals

- Preserve current Qreata user flows and UI behavior.
- Replace Supabase-as-backend assumptions with explicit services and contracts.
- Bundle `qreata-chrome-extension` as an enterprise/on-prem component.
- Support customer-owned infrastructure and customer-selected OpenAI-compatible LLM endpoints.
- Use self-hosted open-source STT with a CPU-friendly default path.

## Workspace layout

- `apps/web` — user-facing Next.js app
- `apps/api` — backend API and orchestration layer
- `apps/stt` — bundled local speech-to-text service for box deployments
- `apps/worker` — async job runners for media/AI/STT pipelines
- `packages/contracts` — shared API/domain contracts
- `packages/domain` — core use cases and interfaces
- `packages/config` — runtime configuration and environment schema
- `deploy/docker` — local and on-prem deployment baseline
- `docs` — product, architecture, parity, and migration specs

## Status

This repository now contains a working box core with a usable editor/document flow:

- shared contracts for auth/session, extension handoff/config/uploads, video library, folders/tags, edit state, transcript, chapters, render jobs, and AI documents/scenarios
- a real `apps/api` runtime with persistent local state in `QREATA_BOX_DATA_DIR`
- working auth/session flows for web and extension handoff
- extension-facing multipart upload contract through `box-api`
- video library CRUD, folders, tags, edit state, and authenticated video streaming
- transcript/chapter generation foundation
- bundled local STT service with CPU-oriented `faster-whisper` baseline
- AI scenario management and document generation over SSE
- render job foundation with persisted output playback
- Next.js product surfaces for `/`, `/auth`, `/my-videos`, `/auth/extension-login`, `/dashboard`, `/scenarios`, `/edit/[videoId]`, `/share/[videoId]`, `/embed/[videoId]`

## Implementation principles

1. UI and behavior should remain functionally equivalent to current Qreata unless explicitly changed.
2. Web clients should not talk directly to Postgres, object storage, or third-party SaaS APIs.
3. Extension should talk to `box-api`, not directly to Supabase.
4. Long-running work must go through durable jobs and workers.
5. AI integrations must use a single OpenAI-compatible contract.
6. STT must default to a self-hosted open-source runtime with CPU operation support.

## Current vertical slice

Implemented now:

- `POST /api/auth/register`
- `POST /api/auth/login`
- `GET /api/auth/session`
- `POST /api/auth/logout`
- `POST /api/extension/auth/session`
- `POST /api/extension/auth/exchange`
- `GET /api/extension/config`
- `GET /api/extension/limits`
- `POST /api/extension/uploads/init`
- `PUT /api/extension/uploads/:uploadId/part`
- `POST /api/extension/uploads/:uploadId/complete`
- `GET /api/extension/videos`
- `GET /api/extension/videos/:id`
- `GET/POST /api/videos`
- `GET/PATCH/DELETE /api/videos/:id`
- `GET/PUT/DELETE /api/videos/:id/edit-state`
- `GET/POST /api/videos/:id/transcript`
- `GET/POST /api/videos/:id/chapters`
- `GET /api/videos/:id/stream`
- `POST /api/videos/render`
- `GET /api/videos/render/:jobId`
- `GET /api/videos/render/:jobId/stream`
- `GET/POST /api/video-folders`
- `GET/POST /api/video-tags`
- `GET/POST /api/ai/scenarios`
- `PUT/DELETE /api/ai/scenarios/:id`
- `GET/POST /api/ai/documents`
- `PATCH/DELETE /api/ai/documents/:id`
- `POST /api/ai/generate`
- `GET /api/public/videos/:id`
- `GET /api/public/videos/:id/stream`
- `POST /api/views/record`
- `GET /api/dashboard/stats`

## Local run

1. Install dependencies:
   `npm install`
2. Start the local STT service:
   `npm run dev:stt`
3. Start the API:
   `npm run dev:api`
4. Start the web app:
   `NEXT_PUBLIC_BOX_API_URL=http://localhost:4000 npm run dev:web`

Production-style local start:

1. `npm run build`
2. `npm run start:stt`
3. `npm run start:api`
4. `npm run start:web`

Smoke test:

- `npm run smoke:user-flow`

Default seeded account:

- `demo@qreata.box`
- `demo12345`

Local persistent state is stored in `.qreata-box-data` by default.

The bundled STT runtime lives in `apps/stt` and uses local `faster-whisper` on CPU by default. Install its Python dependencies with:

- `pip3 install -r apps/stt/requirements.txt`
- `npm run warmup:stt`

## Mac mini deployment

There is now a native macOS deployment baseline in [docs/MAC_MINI_DEPLOYMENT.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/docs/MAC_MINI_DEPLOYMENT.md) with:

- launchd service files
- production run scripts
- env template
- repeatable smoke script for user-level verification

## VPS / Docker deployment

There is also a container baseline for VPS and on-prem Linux hosts in `deploy/docker`:

1. Copy `deploy/docker/.env.example` to `deploy/docker/.env`
2. Fill in:
   - public URLs
   - `QREATA_BOX_LLM_BASE_URL`
   - `QREATA_BOX_LLM_API_KEY`
3. Start the stack:
   `docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml up -d --build`
4. Check health:
   - public app: `http://localhost/auth`
   - proxy: `http://localhost/healthz`
   - api: `http://127.0.0.1:4000/healthz`
   - stt: `http://127.0.0.1:8080/healthz`
5. Run the end-to-end smoke:
   `./deploy/docker/run-smoke.sh`

This stack includes:

- `proxy` — single public entrypoint for `/` and `/api`
- `web` — Next.js UI
- `api` — box backend with persistent `/data`
- `stt` — bundled local `faster-whisper` service with persistent model cache

The API container includes `ffmpeg`, so extension ingest normalization, timeline saves, and render foundation work inside the containerized deployment too.

## Box extension configuration

The private box extension lives in `apps/extension-box`.

It is now configured at build time for a concrete customer box via:

- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`
- `QREATA_BOX_EXTENSION_PRODUCT_NAME`

Detailed setup and private distribution notes are in [docs/BOX_EXTENSION_DEPLOYMENT.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/docs/BOX_EXTENSION_DEPLOYMENT.md).

## License

This repository is source-available under a dual-license model.

- Personal, hobby, research, and other noncommercial use is allowed under [LICENSE](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE).
- Commercial use requires a separate commercial license. See [COMMERCIAL_LICENSE.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/COMMERCIAL_LICENSE.md).

Examples of use that require a commercial license:

- use by a company for internal business operations
- use by an agency, freelancer, or contractor in paid client work
- bundling this software into a paid product or service
- offering hosted, managed, OEM, or white-label versions

Plain-language examples are in [LICENSE-FAQ.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE-FAQ.md).
