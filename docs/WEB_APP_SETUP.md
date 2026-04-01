# Web App Setup

This guide explains how to run the web product, enable AI, and bring up the stack locally or on a Linux server.

## Quick Local Start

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

## AI Setup

If you want AI features, create the env file first:

```bash
npm run box:env:init
```

Then open `deploy/docker/.env` and set:

```env
QREATA_BOX_LLM_API_KEY=your-key
```

Optional:

```env
QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1
```

## Core Commands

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

## Basic Production Setup

For a real server, update these values in `deploy/docker/.env`:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS`

Example single-domain configuration:

```env
QREATA_BOX_APP_URL=https://box.company.com
QREATA_BOX_API_URL=https://box.company.com/api
NEXT_PUBLIC_BOX_API_URL=https://box.company.com/api
QREATA_BOX_PROXY_SERVER_NAME=box.company.com
QREATA_BOX_CORS_ALLOWED_ORIGINS=https://box.company.com
```

The built-in proxy runs in HTTP-first mode. For public internet access, add TLS termination through your reverse proxy, ingress, or tunnel.
