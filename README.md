# qreata-box

Self-hosted video workspace for teams. Screen recording, video collaboration, auto-transcripts, AI chapters, document generation, and team sharing on your own infrastructure.

Cloud version: [qreata.ru](https://qreata.ru)

## Лицензия

- **Personal (бесплатно):** self-host для одного пользователя в личных целях.
- **Company (60 000 ₽):** безлимит пользователей в компании, lifetime updates до 2035-05-01. Купить: hi@qreata.ru
- **OEM / Reseller (по запросу):** для перепродажи, ребрендинга и SaaS-моделей.

Подробнее: [COMMERCIAL_LICENSE.md](./COMMERCIAL_LICENSE.md) · [LICENSE-FAQ.md](./LICENSE-FAQ.md) · [PRICING.md](./PRICING.md)

Исходный код распространяется под [Business Source License 1.1](./LICENSE). Через 10 лет (2035-05-01) автоматически переходит в Apache 2.0.

## Features

- Screen recording and video upload via web app and Chrome extension
- Video library with folders, tags, and share links
- Automatic transcription via built-in local STT (faster-whisper, CPU)
- Automatic chapter generation via LLM (OpenRouter, OpenAI, or custom)
- AI document generation with customizable scenarios
- Video editor with timeline, zoom regions, and background effects
- Employee management with email invitations
- Admin panel: LLM settings, SMTP email, branding (name, logo)
- No external database required (file-based storage)
- No storage limits

## Quick Start (Docker)

### 1. Clone and configure

```bash
git clone https://github.com/esporykhin/qreata-box.git
cd qreata-box
```

**For localhost:**

```bash
npm run box:env:init
```

**For a domain (production):**

```bash
npm run box:env:init -- yourdomain.com
```

This generates `deploy/docker/.env` with correct URLs, ports, CORS, and a random worker token.

### 2. Build and start

```bash
npm run box:up
```

First build takes a few minutes (downloads dependencies, STT model).

### 3. Set up SSL (production only)

Install [Caddy](https://caddyserver.com/) on the host for automatic SSL:

```bash
apt install caddy
```

Create `/etc/caddy/Caddyfile`:

```
yourdomain.com {
    reverse_proxy localhost:8080
}
```

```bash
systemctl restart caddy
```

### 4. Open and register

- `http://localhost/auth` (local) or `https://yourdomain.com/auth` (production)
- The **first registered user** becomes the admin automatically
- Admin can configure LLM, SMTP, branding, and invite employees from Settings

### 5. Install the Chrome extension

- Log in, go to Account page
- Click "Download extension"
- Unpack the ZIP, load as unpacked extension in `chrome://extensions`
- Extension is pre-configured for your deployment URL

## Admin Settings

Available at `/settings` (admin only):

**LLM** - configure AI provider (OpenRouter / OpenAI / custom), API key, select models for chapter generation and document generation. Models are fetched from the provider.

**SMTP** - configure email server for employee invitations and password resets. Supports SSL/TLS. Test connection button included.

**Branding** - set custom product name and logo. Applied across all pages.

## Employee Management

Available at `/employees` (admin only):

- Invite employees by email (sends invitation link)
- Invited employees set their password via the link
- Remove employees
- If SMTP is not configured, invite tokens are logged to console

## Architecture

```
                    Caddy (SSL)
                        |
                    Nginx Proxy (:8080)
                   /           \
              Next.js Web    Node.js API --- STT (faster-whisper)
                               |
                            Worker (background jobs)
```

5 Docker containers:
- `proxy` - nginx reverse proxy, routes `/api` to API, everything else to web
- `web` - Next.js UI
- `api` - backend with auth, uploads, video library, AI, transcripts
- `worker` - background jobs (transcription, chapters, renders)
- `stt` - local speech-to-text (faster-whisper, CPU)

Persistent data in Docker volumes:
- `qreata_box_api_data` - videos, thumbnails, runtime state, branding
- `qreata_box_stt_models` - downloaded STT models

## Video Processing Pipeline

1. Extension records screen -> uploads video to API
2. API normalizes to MP4 (ffmpeg) + generates thumbnail
3. Redirects user to edit page with "processing" indicator
4. Worker auto-transcribes via local STT
5. Worker auto-generates chapters via LLM (if configured)
6. Edit page polls and shows progress in real-time

## API Endpoints

### Auth
- `POST /api/auth/register`, `POST /api/auth/login`, `POST /api/auth/logout`
- `GET /api/auth/session` (returns role)
- `POST /api/auth/forgot-password`, `POST /api/auth/reset-password`
- `POST /api/auth/accept-invite`

### Videos
- `GET/POST /api/videos`, `GET/PATCH/DELETE /api/videos/:id`
- `GET /api/videos/:id/stream`, `GET /api/videos/:id/thumbnail`
- `GET/POST /api/videos/:id/transcript`, `GET/POST /api/videos/:id/chapters`
- `GET/PUT/DELETE /api/videos/:id/edit-state`
- `POST /api/videos/render`, `GET /api/videos/render/:id/stream`

### Extension
- `GET /api/extension/config`, `GET /api/extension/download`
- `POST /api/extension/uploads/init`, `PUT /api/extension/uploads/:id/part`
- `POST /api/extension/uploads/:id/complete`

### Admin Settings
- `GET/PUT /api/settings/llm`, `GET /api/settings/llm/models`
- `GET/PUT /api/settings/branding`, `POST /api/settings/branding/logo`
- `GET/PUT /api/settings/smtp`, `POST /api/settings/smtp/test`

### Employees
- `GET /api/employees`, `POST /api/employees/invite`
- `DELETE /api/employees/:id`

### Public
- `GET /api/branding` (no auth)
- `GET /api/branding/logo` (no auth)
- `GET /api/public/videos/:id`, `GET /api/public/videos/:id/stream`

## Workspace Structure

```
apps/
  web          - Next.js UI
  api          - backend API
  stt          - Python STT service (faster-whisper)
  worker       - background job processor
  extension-box - Chrome extension

packages/
  contracts    - shared API types
  domain       - business logic
  config       - runtime configuration

deploy/docker/ - Docker Compose deployment
docs/          - documentation
```

## Local Development

```bash
npm install
npm run dev:stt     # start STT service
npm run dev:api     # start API
npm run dev:worker  # start worker
NEXT_PUBLIC_BOX_API_URL=http://localhost:4000 npm run dev:web
```

## Documentation

- [VPS Docker Deployment](docs/VPS_DOCKER_DEPLOYMENT.md)
- [Extension Setup](docs/EXTENSION_SETUP.md)
- [Employee Access](docs/EMPLOYEE_ACCESS.md)
- [Product Specification](docs/BOX_PRODUCT_SPEC.md)
