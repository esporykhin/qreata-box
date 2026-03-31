# Qreata Box Product Specification

## Обзор продукта

`qreata-box` - self-hosted видеоплатформа для команд, которым нужны запись экрана, совместная работа с видео, транскрипция и AI-документы на собственной инфраструктуре.

Продукт рассчитан на корпоративное развертывание с простой операционной моделью:

- браузерное веб-приложение;
- приватное Chrome-расширение для записи и загрузки;
- локальный speech-to-text runtime;
- интеграция с OpenAI-compatible AI-провайдером;
- хранение данных и runtime в инфраструктуре клиента.

## Цели продукта

- дать командам внутренний инструмент для записи экрана и обмена видео;
- обеспечить транскрипты, главы и AI-документы без зависимости от управляемого внешнего backend;
- поддерживать on-prem, VPS и другие deployment-модели с полным контролем клиента;
- сделать установку, обновление и эксплуатацию максимально простыми.

## Ключевые возможности

В состав продукта входят:

- аутентификация пользователей и сессии;
- загрузка, хранение, стриминг и воспроизведение видео;
- папки, теги и организация библиотеки;
- публичные и встраиваемые share pages;
- edit state и render pipeline;
- генерация транскриптов и глав;
- AI scenarios и generated documents;
- запись и upload flows через extension;
- административные и deployment-настройки;
- licensing и edition controls.

Вне scope:

- платежи и billing;
- маркетинговый сайт и public growth pages;
- newsletter или blog platform features;
- посторонние CMS и publishing-функции.

## Архитектура продукта

### `apps/web`

Ответственность:

- product UI;
- authenticated workspace flows;
- share и embed surfaces;
- editor и document interfaces;
- admin и setup surfaces.

Правила:

- браузерные клиенты не должны ходить напрямую в базу данных;
- браузерные клиенты не должны ходить напрямую в object storage;
- все бизнес-операции проходят через `apps/api`.

### `apps/api`

Ответственность:

- auth и session API;
- video library и share API;
- extension-facing API;
- orchestration для transcript, chapters и render;
- AI generation API;
- admin и system API.

Правила:

- владеет публичным API-контрактом продукта;
- принимает решения по authentication и authorization;
- изолирует storage, provider и infrastructure details от клиентов.

### `apps/worker`

Ответственность:

- долгие media и AI jobs;
- transcript и chapter jobs;
- render и maintenance jobs.

Правила:

- только durable background processing;
- явная обработка retry и failure-состояний;
- сохранение progress state.

## Модель деплоя

Рекомендуемая схема развертывания:

- reverse proxy;
- web service;
- API service;
- STT service;
- постоянный volume для runtime data;
- постоянный volume для кэша STT-моделей.

Референсная инфраструктура:

- Docker Compose для single-node deployment;
- VPS или on-prem Linux host под управлением клиента;
- OpenAI-compatible LLM endpoint;
- self-hosted CPU-friendly STT runtime.

## Правила интеграции

### AI provider

На уровне продуктового контракта поддерживаются только OpenAI-compatible API.

Типичные варианты:

- OpenAI;
- OpenRouter;
- vLLM-based gateways;
- enterprise AI gateways с совместимым API;
- локальные или private gateways с OpenAI-compatible интерфейсом.

### Speech-to-text

STT должен поддерживать:

- self-hosted deployment;
- open-source runtime path;
- работу на CPU.

Встроенный дефолт - локальный `faster-whisper` runtime.

### Browser extension

Расширение должно общаться только с `box-api`.

Обязательные extension API:

- `POST /api/extension/auth/session`
- `POST /api/extension/auth/exchange`
- `GET /api/extension/config`
- `GET /api/extension/limits`
- `POST /api/extension/uploads/init`
- `PUT /api/extension/uploads/{uploadId}/part`
- `POST /api/extension/uploads/{uploadId}/complete`
- `GET /api/extension/videos`
- `GET /api/extension/videos/{id}`

## Данные продукта

Основные сущности:

- users;
- sessions;
- organizations и memberships;
- videos;
- views и comments;
- folders и tags;
- transcripts и transcript segments;
- chapters;
- render jobs;
- AI scenarios;
- generated documents;
- feature и license flags.

Исключенные домены:

- billing и subscription objects;
- публичный marketing content;
- newsletter и campaign entities;
- посторонние CMS structures.

## Эксплуатационные требования

- long-running jobs должны переживать рестарты;
- загруженные файлы и generated outputs должны храниться в storage под контролем клиента;
- AI-провайдер должен переключаться только через endpoint и key settings;
- STT должен работать локально без зависимости от стороннего speech API;
- deployment должен оставаться посильным для небольшой команды на одном Linux-хосте.

## Критерии успеха

- новый deployment можно запустить через минимальный setup flow;
- web и extension flows работают поверх одного backend contract;
- transcripts, chapters и AI generation работают без управляемого внешнего backend;
- данные продукта остаются под контролем клиента;
- систему может понять и поддерживать внутренняя engineering или IT-команда.
