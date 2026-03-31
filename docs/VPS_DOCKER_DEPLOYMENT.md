# VPS Docker Deployment

Это стандартный вариант запуска `qreata-box` на Linux VPS.

## Что запускается

- `proxy` — единый публичный reverse proxy для приложения и `/api`
- `web` — Next.js product UI
- `api` — box backend, auth, uploads, video library, AI, transcript/chapter orchestration
- `stt` — встроенный локальный CPU-friendly `faster-whisper` сервис

Постоянные данные хранятся в Docker volumes:

- `qreata_box_api_data` — загруженные видео, runtime state и rendered outputs
- `qreata_box_stt_models` — скачанные STT models

## Требования

- Docker
- Docker Compose v2
- достаточно места на диске для видео и STT model cache
- ключ от OpenAI-compatible LLM provider, если нужны AI document/scenario generation

## Настройка

1. Создайте env-файл:

```bash
npm run box:env:init
```

2. Откройте `deploy/docker/.env`.

Минимально полезное изменение:

- задайте `QREATA_BOX_LLM_API_KEY`, если нужны AI-функции

Опциональные production-настройки:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_LLM_BASE_URL`

Для OpenRouter:

- `QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1`

Для single-domain VPS setup:

- `QREATA_BOX_APP_URL=https://your-domain.com`
- `QREATA_BOX_API_URL=https://your-domain.com/api`
- `NEXT_PUBLIC_BOX_API_URL=https://your-domain.com/api`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS=https://your-domain.com`
- `QREATA_BOX_PROXY_SERVER_NAME=your-domain.com`

Для HTTPS завершайте TLS:

- во внешнем load balancer / Cloudflare tunnel / managed ingress
- или расширьте `proxy` service, примонтировав сертификаты и добавив HTTPS server block

3. Соберите и запустите стек:

```bash
npm run box:up
```

4. Проверьте health сервисов:

```bash
docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml ps
curl http://127.0.0.1/healthz
curl http://127.0.0.1:4000/healthz
curl http://127.0.0.1:8080/healthz
```

5. Откройте продукт:

- `http://<your-host>/auth`

6. Прогоните smoke-check:

```bash
./deploy/docker/run-smoke.sh
```

## Примечания

- `proxy` service публикует продукт на одном публичном порту и маршрутизирует `/api` в backend.
- `api` image уже включает `ffmpeg`, поэтому upload normalization в `mp4`, timeline save flows и базовый render работают внутри контейнера.
- `stt` service работает локально внутри стека и не требует стороннего speech API.
- первый запуск STT может быть дольше, потому что модель скачивается в `qreata_box_stt_models`.
- встроенный proxy setup работает в HTTP-first режиме, поэтому для публичного интернета добавьте TLS termination.
- чтобы остановить стек:

```bash
npm run box:down
```
