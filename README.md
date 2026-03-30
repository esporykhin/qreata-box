# qreata-box

`qreata-box` - self-hosted версия Qreata с упором на UX-паритет с текущим SaaS-продуктом и архитектурой, пригодной для on-prem развертывания.

## Зачем этот репозиторий

- сохранить текущие пользовательские сценарии и поведение интерфейса Qreata;
- убрать жесткую привязку к Supabase и заменить ее явными сервисами и контрактами;
- поставлять `qreata-chrome-extension` как часть box/on-prem решения;
- поддерживать инфраструктуру клиента и выбранные им OpenAI-compatible LLM endpoint'ы;
- использовать self-hosted open-source STT по умолчанию.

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

## Принципы реализации

1. UI и поведение должны оставаться функционально эквивалентными текущему Qreata, если иное не согласовано явно.
2. Веб-клиенты не должны напрямую ходить в Postgres, object storage или сторонние SaaS API.
3. Extension должен работать через `box-api`, а не напрямую с Supabase.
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

## Локальный запуск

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

## VPS / Docker deployment

Для VPS и Linux on-prem есть контейнерный baseline в `deploy/docker`:

1. Скопировать `deploy/docker/.env.example` в `deploy/docker/.env`.
2. Заполнить:
   - public URLs;
   - `QREATA_BOX_LLM_BASE_URL`;
   - `QREATA_BOX_LLM_API_KEY`.
3. Поднять стек:
   `docker compose --env-file deploy/docker/.env -f deploy/docker/docker-compose.yml up -d --build`
4. Проверить health:
   - публичное приложение: `http://localhost/auth`
   - proxy: `http://localhost/healthz`
   - api: `http://127.0.0.1:4000/healthz`
   - stt: `http://127.0.0.1:8080/healthz`
5. Прогнать end-to-end smoke:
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

Подробности по сборке и приватной дистрибуции - в [docs/BOX_EXTENSION_DEPLOYMENT.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/docs/BOX_EXTENSION_DEPLOYMENT.md).

## Лицензия

Репозиторий распространяется по source-available dual-license модели.

- Личное использование, хобби, исследование и другой noncommercial use разрешены по [LICENSE](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE).
- Коммерческое использование требует отдельной коммерческой лицензии. См. [COMMERCIAL_LICENSE.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/COMMERCIAL_LICENSE.md).

Примеры случаев, когда нужна коммерческая лицензия:

- использование компанией для внутренних бизнес-задач;
- использование агентством, фрилансером или подрядчиком в оплачиваемой клиентской работе;
- встраивание этого ПО в платный продукт или сервис;
- запуск hosted, managed, OEM или white-label версии.

Человеческое описание правил - в [LICENSE-FAQ.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/LICENSE-FAQ.md).
