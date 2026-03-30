# Web App Setup

This guide explains how to start the web product, configure AI, and run the stack locally or on a Linux host.

## Local quick start

1. Install dependencies:

```bash
npm install
```

2. Start the product:

```bash
npm run box:up
```

3. Open:

- app: `http://localhost/auth`
- proxy health: `http://localhost/healthz`
- API health: `http://127.0.0.1:4000/healthz`
- STT health: `http://127.0.0.1:8080/healthz`

## AI setup

If you want AI generation, initialize the env file:

```bash
npm run box:env:init
```

Then edit `deploy/docker/.env` and set:

```env
QREATA_BOX_LLM_API_KEY=your-key
```

Optional:

```env
QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1
```

## Common commands

Start or rebuild the stack:

```bash
npm run box:up
```

Stop the stack:

```bash
npm run box:down
```

View logs:

```bash
npm run box:logs
```

Run the smoke check:

```bash
./deploy/docker/run-smoke.sh
```

## Production basics

For a real server, update these values in `deploy/docker/.env`:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS`

Single-domain example:

```env
QREATA_BOX_APP_URL=https://box.company.com
QREATA_BOX_API_URL=https://box.company.com/api
NEXT_PUBLIC_BOX_API_URL=https://box.company.com/api
QREATA_BOX_PROXY_SERVER_NAME=box.company.com
QREATA_BOX_CORS_ALLOWED_ORIGINS=https://box.company.com
```

The bundled proxy is HTTP-first. For public internet access, add TLS termination with your preferred reverse proxy, ingress, or tunnel.
