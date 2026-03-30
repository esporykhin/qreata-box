# Web App Setup

Этот гайд объясняет, как запустить веб-продукт, включить AI и поднять стек локально или на Linux-сервере.

## Быстрый локальный старт

1. Установите зависимости:

```bash
npm install
```

2. Запустите продукт:

```bash
npm run box:up
```

3. Откройте:

- приложение: `http://localhost/auth`
- health proxy: `http://localhost/healthz`
- health API: `http://127.0.0.1:4000/healthz`
- health STT: `http://127.0.0.1:8080/healthz`

## Настройка AI

Если нужны AI-функции, сначала создайте env-файл:

```bash
npm run box:env:init
```

Потом откройте `deploy/docker/.env` и задайте:

```env
QREATA_BOX_LLM_API_KEY=your-key
```

Опционально:

```env
QREATA_BOX_LLM_BASE_URL=https://openrouter.ai/api/v1
```

## Основные команды

Запустить или пересобрать стек:

```bash
npm run box:up
```

Остановить стек:

```bash
npm run box:down
```

Посмотреть логи:

```bash
npm run box:logs
```

Прогнать smoke-проверку:

```bash
./deploy/docker/run-smoke.sh
```

## Базовая production-настройка

Для реального сервера обновите эти значения в `deploy/docker/.env`:

- `QREATA_BOX_APP_URL`
- `QREATA_BOX_API_URL`
- `NEXT_PUBLIC_BOX_API_URL`
- `QREATA_BOX_PROXY_SERVER_NAME`
- `QREATA_BOX_CORS_ALLOWED_ORIGINS`

Пример single-domain конфигурации:

```env
QREATA_BOX_APP_URL=https://box.company.com
QREATA_BOX_API_URL=https://box.company.com/api
NEXT_PUBLIC_BOX_API_URL=https://box.company.com/api
QREATA_BOX_PROXY_SERVER_NAME=box.company.com
QREATA_BOX_CORS_ALLOWED_ORIGINS=https://box.company.com
```

Встроенный proxy работает в HTTP-first режиме. Для публичного доступа из интернета добавьте TLS termination через ваш reverse proxy, ingress или tunnel.
