# qreata-box

`qreata-box` - self-hosted платформа для записи экрана, работы с видео, транскриптами, AI-документами и командного шаринга на собственной инфраструктуре.

Cloud-версия продукта: [qreata.ru](https://qreata.ru)

Лицензия:

- личное и noncommercial использование: [LICENSE](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE)
- коммерческое использование и компании: [COMMERCIAL_LICENSE.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/COMMERCIAL_LICENSE.md)
- короткое объяснение правил: [LICENSE-FAQ.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE-FAQ.md)

## Что это

- запись экрана и загрузка видео через web и Chrome extension;
- библиотека видео, папки, теги и share-ссылки;
- транскрипты, главы и AI-generation поверх OpenAI-compatible API;
- self-hosted deployment без привязки к внешнему backend;
- локальный STT runtime по умолчанию.

## Быстрый старт

Одна команда:

```bash
npm run box:up
```

После запуска откройте:

- приложение: `http://localhost/auth`
- health: `http://localhost/healthz`

Если нужны AI-фичи, инициализируйте env-файл и укажите только один ключ:

```bash
npm run box:env:init
```

Дальше откройте `deploy/docker/.env` и заполните:

```env
QREATA_BOX_LLM_API_KEY=your-key
```

## Документация

- веб-продукт и запуск: [WEB_APP_SETUP.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/WEB_APP_SETUP.md)
- настройка расширения: [EXTENSION_SETUP.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EXTENSION_SETUP.md)
- доступ для сотрудников: [EMPLOYEE_ACCESS.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EMPLOYEE_ACCESS.md)
- продуктовый spec: [BOX_PRODUCT_SPEC.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/BOX_PRODUCT_SPEC.md)
- подробный VPS guide: [VPS_DOCKER_DEPLOYMENT.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/VPS_DOCKER_DEPLOYMENT.md)

## Структура workspace

- `apps/web` - пользовательский Next.js интерфейс;
- `apps/api` - backend API и orchestration layer;
- `apps/stt` - локальный speech-to-text сервис для box-развертываний;
- `apps/worker` - фоновые job runners для media/AI/STT pipeline;
- `packages/contracts` - общие API и доменные контракты;
- `packages/domain` - core use cases и интерфейсы;
- `packages/config` - runtime-конфигурация и схема env;
- `deploy/docker` - базовый вариант локального и on-prem деплоя;
- `docs` - продуктовые и архитектурные документы.

## Текущее состояние

Сейчас в репозитории уже есть рабочее ядро box-версии с базовым редактором и document flow:

- общие контракты для auth/session, extension handoff/config/uploads, video library, folders/tags, edit state, transcript, chapters, render jobs и AI documents/scenarios;
- реальный runtime в `apps/api` с постоянным локальным состоянием в `QREATA_BOX_DATA_DIR`;
- рабочие auth/session flow для веба и extension handoff;
- extension-facing multipart upload через `box-api`;
- CRUD для видеотеки, папок, тегов, edit state и защищенного видеостриминга;
- основа для transcript/chapter generation;
- встроенный локальный STT-сервис на базе CPU-oriented `faster-whisper`;
- управление AI-сценариями и генерация документов через SSE;
- основа render jobs с сохранением результата и playback;
- продуктовые поверхности Next.js для `/`, `/auth`, `/my-videos`, `/auth/extension-login`, `/dashboard`, `/scenarios`, `/edit/[videoId]`, `/share/[videoId]`, `/embed/[videoId]`.

## Архитектурные принципы

1. Веб-клиенты не должны напрямую ходить в Postgres, object storage или сторонние API.
2. Все бизнес-операции проходят через `apps/api`.
3. Extension должен работать через `box-api`.
4. Долгие операции должны идти через durable jobs и workers.
5. AI-интеграции должны использовать единый OpenAI-compatible контракт.
6. STT по умолчанию должен работать на self-hosted open-source runtime с поддержкой CPU.

## Реализованный vertical slice

Сейчас реализованы:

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

## Локальная разработка

Если нужен режим разработки вместо Docker:

1. Установить зависимости:
   `npm install`
2. Поднять локальный STT-сервис:
   `npm run dev:stt`
3. Запустить API:
   `npm run dev:api`
4. Запустить веб:
   `NEXT_PUBLIC_BOX_API_URL=http://localhost:4000 npm run dev:web`

Локальный запуск в production-режиме:

1. `npm run build`
2. `npm run start:stt`
3. `npm run start:api`
4. `npm run start:web`

Smoke-тест:

- `npm run smoke:user-flow`

Тестовый аккаунт по умолчанию:

- `demo@qreata.box`
- `demo12345`

Локальное постоянное состояние по умолчанию хранится в `.qreata-box-data`.

STT runtime находится в `apps/stt` и по умолчанию использует локальный `faster-whisper` на CPU. Для него нужно установить Python-зависимости:

- `pip3 install -r apps/stt/requirements.txt`
- `npm run warmup:stt`

## Docker deployment

Для VPS и Linux on-prem есть контейнерный baseline в `deploy/docker`:

1. Инициализировать env при необходимости:
   `npm run box:env:init`
2. Поднять стек:
   `npm run box:up`
3. Проверить health:
   - публичное приложение: `http://localhost/auth`
   - proxy: `http://localhost/healthz`
   - api: `http://127.0.0.1:4000/healthz`
   - stt: `http://127.0.0.1:8080/healthz`
4. Прогнать end-to-end smoke:
   `./deploy/docker/run-smoke.sh`

В этот стек входят:

- `proxy` - единая публичная точка входа для `/` и `/api`;
- `web` - Next.js UI;
- `api` - box backend с постоянным `/data`;
- `stt` - встроенный локальный `faster-whisper` сервис с постоянным кэшем моделей.

В API-контейнер уже включен `ffmpeg`, поэтому normalizing ingest, сохранение таймлайна и базовый рендер работают и в контейнерном деплое.

## Конфигурация box extension

Приватное box-extension лежит в `apps/extension-box`.

Сейчас оно конфигурируется на этапе сборки под конкретный box через:

- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`
- `QREATA_BOX_EXTENSION_PRODUCT_NAME`

Подробности по сборке и выдаче сотрудникам:

- [EXTENSION_SETUP.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EXTENSION_SETUP.md)
- [EMPLOYEE_ACCESS.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EMPLOYEE_ACCESS.md)

## Лицензия

Репозиторий распространяется по source-available dual-license модели.

Примеры случаев, когда нужна коммерческая лицензия:

- использование компанией для внутренних бизнес-задач;
- использование агентством, фрилансером или подрядчиком в оплачиваемой клиентской работе;
- встраивание этого ПО в платный продукт или сервис;
- запуск hosted, managed, OEM или white-label версии.

Человеческое описание правил - в [LICENSE-FAQ.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE-FAQ.md).
