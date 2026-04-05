# VPS Docker Deployment

Standard deployment of qreata-box on a Linux VPS.

## Requirements

- Ubuntu 22.04+ (or any Linux with Docker)
- Docker Engine + Docker Compose v2
- 4+ vCPU, 8+ GB RAM recommended
- Domain name (optional, for HTTPS)

## Step 1: Install Docker

```bash
curl -fsSL https://get.docker.com | sh
```

## Step 2: Clone the repo

```bash
git clone https://github.com/esporykhin/qreata-box.git /opt/qreata-box
cd /opt/qreata-box
```

## Step 3: Generate configuration

**For localhost (testing):**

```bash
npm run box:env:init
```

**For a domain (production):**

```bash
npm run box:env:init -- yourdomain.com
```

This creates `deploy/docker/.env` with:
- Correct URLs (APP_URL, API_URL, CORS)
- Non-conflicting ports (proxy:8080, STT:8081 for domain; proxy:80 for localhost)
- Random worker token
- Proxy server name matching your domain

**Do not edit .env manually unless you know what you're doing.**

## Step 4: Build and start

```bash
npm run box:up
```

First build downloads all dependencies and the STT model. Takes 3-5 minutes.

## Step 5: Set up SSL (production with domain)

Install Caddy for automatic Let's Encrypt certificates:

```bash
apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
apt update && apt install -y caddy
```

Configure `/etc/caddy/Caddyfile`:

```
yourdomain.com {
    reverse_proxy localhost:8080
}
```

```bash
systemctl restart caddy
```

Caddy automatically obtains and renews SSL certificates. Make sure your domain's A record points to your server IP.

## Step 6: Register and configure

1. Open `https://yourdomain.com/auth` (or `http://localhost/auth`)
2. Register the first account -- it becomes **admin** automatically
3. Go to **Settings** (admin only):
   - **LLM**: set provider (OpenRouter/OpenAI), API key, select models for chapters and documents
   - **SMTP**: configure email for invitations and password resets
   - **Branding**: set product name and upload logo
4. Go to **Employees** to invite team members by email
5. Go to **Account** to download the Chrome extension

## What Runs

| Service | Port | Description |
|---------|------|-------------|
| proxy | 8080 (or 80) | Nginx reverse proxy, routes /api to API |
| web | 3010 (internal) | Next.js UI |
| api | 4000 (internal) | Backend: auth, uploads, video library, AI |
| worker | none | Background: transcription, chapters, renders |
| stt | 8081 (internal) | Local speech-to-text (faster-whisper) |

## Persistent Data

Docker volumes (survive container restarts and rebuilds):

- `qreata_box_api_data` -- videos, thumbnails, state, branding, uploads
- `qreata_box_stt_models` -- downloaded Whisper models

## Health Checks

```bash
curl http://127.0.0.1:8080/healthz   # proxy
curl http://127.0.0.1:4000/healthz   # api
curl http://127.0.0.1:8081/healthz   # stt
```

## Common Operations

```bash
npm run box:up      # start/rebuild
npm run box:down    # stop all
npm run box:logs    # view logs
```

## Updating

```bash
cd /opt/qreata-box
git pull
npm run box:up    # rebuilds changed containers
```

## Notes

- The first STT request downloads the Whisper model (~140MB for base). Subsequent requests use the cache.
- Uploaded videos are auto-normalized to MP4 with thumbnail generation.
- Transcription and chapter generation happen automatically in the background.
- The Chrome extension is built inside the API container with the correct deployment URL. Download it from the Account page.
- Storage is unlimited -- limited only by your disk space.
- If SMTP is not configured, invitation tokens are logged to the API console.
