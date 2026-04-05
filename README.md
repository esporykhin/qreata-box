# qreata-box

`qreata-box` is a self-hosted video workspace for screen recording, video collaboration, transcripts, AI documents, and team sharing on your own infrastructure.

Cloud version: [qreata.ru](https://qreata.ru)

License:

- personal and noncommercial use: [LICENSE](LICENSE)
- commercial use and company deployments: [COMMERCIAL_LICENSE.md](COMMERCIAL_LICENSE.md)
- plain-language summary: [LICENSE-FAQ.md](LICENSE-FAQ.md)

## What It Is

- screen recording and video upload through the web app and Chrome extension;
- video library, folders, tags, and share links;
- transcripts, chapters, and AI generation over an OpenAI-compatible API;
- self-hosted deployment without dependency on an external managed backend;
- local STT runtime by default.

## Quick Start

Run everything with one command:

```bash
npm run box:up
```

After startup, open:

- app: `http://localhost/auth`
- health: `http://localhost/healthz`

If you want AI features, initialize the env file and set just one key:

```bash
npm run box:env:init
```

Then open `deploy/docker/.env` and fill in:

```env
QREATA_BOX_LLM_API_KEY=your-key
```

## Documentation

- web app setup and runtime: [WEB_APP_SETUP.md](docs/WEB_APP_SETUP.md)
- extension setup: [EXTENSION_SETUP.md](docs/EXTENSION_SETUP.md)
- employee access and rollout: [EMPLOYEE_ACCESS.md](docs/EMPLOYEE_ACCESS.md)
- product specification: [BOX_PRODUCT_SPEC.md](docs/BOX_PRODUCT_SPEC.md)
- detailed VPS guide: [VPS_DOCKER_DEPLOYMENT.md](docs/VPS_DOCKER_DEPLOYMENT.md)

## Workspace Structure

- `apps/web` - user-facing Next.js interface;
- `apps/api` - backend API and orchestration layer;
- `apps/stt` - local speech-to-text service for box deployments;
- `apps/worker` - background job runners for media, AI, and STT pipelines;
- `packages/contracts` - shared API and domain contracts;
- `packages/domain` - core use cases and interfaces;
- `packages/config` - runtime configuration and env schema;
- `deploy/docker` - baseline local and on-prem deployment;
- `docs` - product and architecture documentation.

## Current State

The repository already includes a working box core with a functional editor and document flow:

- shared contracts for auth and session, extension handoff, config, uploads, video library, folders, tags, edit state, transcript, chapters, render jobs, and AI documents and scenarios;
- a real runtime in `apps/api` with persistent local state in `QREATA_BOX_DATA_DIR`;
- working auth and session flows for the web app and extension handoff;
- extension-facing multipart upload through `box-api`;
- CRUD for the video library, folders, tags, edit state, and protected video streaming;
- transcript and chapter generation baseline;
- built-in local STT service based on CPU-friendly `faster-whisper`;
- AI scenario management and document generation over SSE;
- render job baseline with saved output and playback;
- Next.js product surfaces for `/`, `/auth`, `/my-videos`, `/auth/extension-login`, `/dashboard`, `/scenarios`, `/edit/[videoId]`, `/share/[videoId]`, and `/embed/[videoId]`.

## Architecture Principles

1. Web clients must not talk directly to Postgres, object storage, or third-party APIs.
2. All business operations go through `apps/api`.
3. The extension must work through `box-api`.
4. Long-running operations should run through durable jobs and workers.
5. AI integrations should use one shared OpenAI-compatible contract.
6. STT should default to a self-hosted open-source runtime with CPU support.

## Implemented Vertical Slice

Currently implemented:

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

## Local Development

If you want a development workflow instead of Docker:

1. Install dependencies:
   `npm install`
2. Start the local STT service:
   `npm run dev:stt`
3. Start the API:
   `npm run dev:api`
4. Start the worker:
   `npm run dev:worker`
5. Start the web app:
   `NEXT_PUBLIC_BOX_API_URL=http://localhost:4000 npm run dev:web`

Local production-mode startup:

1. `npm run build`
2. `npm run start:stt`
3. `npm run start:api`
4. `npm run start:worker`
5. `npm run start:web`

Smoke test:

- `npm run smoke:user-flow`

Persistent local state is stored in `.qreata-box-data` by default.

The STT runtime lives in `apps/stt` and uses local CPU-based `faster-whisper` by default. Install its Python dependencies with:

- `pip3 install -r apps/stt/requirements.txt`
- `npm run warmup:stt`

## Docker Deployment

For VPS and Linux on-prem, the repo includes a container baseline in `deploy/docker`:

1. Initialize env if needed:
   `npm run box:env:init`
2. Start the stack:
   `npm run box:up`
3. Check health:
   - public app: `http://localhost/auth`
   - proxy: `http://localhost/healthz`
   - api: `http://127.0.0.1:4000/healthz`
   - stt: `http://127.0.0.1:8080/healthz`
4. Run the end-to-end smoke test:
   `./deploy/docker/run-smoke.sh`

This stack includes:

- `proxy` - one public entry point for `/` and `/api`;
- `web` - Next.js UI;
- `api` - box backend with persistent `/data`;
- `worker` - durable background processing for render and transcript/chapter jobs;
- `stt` - built-in local `faster-whisper` service with persistent model cache.

The API container already includes `ffmpeg`, so ingest normalization, timeline persistence, and baseline render flows work in the container deployment too.

## Box Extension Configuration

The private box extension lives in `apps/extension-box`.

It is currently configured at build time for a specific box deployment through:

- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`
- `QREATA_BOX_EXTENSION_PRODUCT_NAME`

For build and rollout details:

- [EXTENSION_SETUP.md](docs/EXTENSION_SETUP.md)
- [EMPLOYEE_ACCESS.md](docs/EMPLOYEE_ACCESS.md)

## License

This repository uses a source-available dual-license model.

Examples of cases that require a commercial license:

- company use for internal business operations;
- agency, freelancer, or contractor use in paid client work;
- embedding this software into a paid product or service;
- offering a hosted, managed, OEM, or white-label version.

See [LICENSE-FAQ.md](LICENSE-FAQ.md) for the plain-language explanation.
