# Qreata Box Product Specification

## Product overview

`qreata-box` is a self-hosted video workspace for teams that want recording, video collaboration, transcription, and AI-assisted document workflows on their own infrastructure.

The product is designed for company-owned deployments with a simple operational model:

- browser-based web application;
- private Chrome extension for recording and upload flows;
- local speech-to-text runtime;
- OpenAI-compatible AI provider integration;
- customer-controlled storage and runtime environment.

## Product goals

- make screen recording and video sharing available inside a private company environment;
- provide transcripts, chapters, and AI-generated documents without requiring a vendor-managed backend;
- support on-prem, VPS, and other customer-controlled deployment models;
- keep the system simple to install, upgrade, and operate.

## Core capabilities

Included in product scope:

- user authentication and sessions;
- video upload, storage, streaming, and playback;
- folders, tags, and library organization;
- public and embedded share pages;
- edit state and render pipeline;
- transcript and chapter generation;
- AI scenarios and generated documents;
- extension-based recording and upload flows;
- admin and deployment configuration surfaces;
- licensing and edition controls.

Out of scope:

- payment and billing flows;
- marketing site and public growth pages;
- newsletter or blog platform features;
- unrelated CMS or publishing tooling.

## Product architecture

### `apps/web`

Responsibilities:

- product UI;
- authenticated workspace flows;
- share and embed surfaces;
- editor and document interfaces;
- admin and setup surfaces.

Rules:

- no direct database access from browser clients;
- no direct object storage access from browser clients;
- all business operations go through `apps/api`.

### `apps/api`

Responsibilities:

- auth and session APIs;
- video library and share APIs;
- extension-facing APIs;
- transcript, chapter, and render orchestration;
- AI generation APIs;
- admin and system APIs.

Rules:

- owns the public product contract;
- owns authentication and authorization decisions;
- isolates storage, provider, and infrastructure details from clients.

### `apps/worker`

Responsibilities:

- long-running media and AI jobs;
- transcript and chapter jobs;
- render and maintenance jobs.

Rules:

- durable background processing only;
- explicit retry and failure handling;
- persisted progress state.

## Deployment model

Recommended deployment shape:

- reverse proxy;
- web service;
- API service;
- STT service;
- persistent volume for runtime data;
- persistent volume for STT model cache.

Reference infrastructure:

- Docker Compose for single-node deployment;
- customer-managed VPS or on-prem Linux host;
- OpenAI-compatible LLM endpoint;
- self-hosted CPU-friendly STT runtime.

## Integration rules

### AI provider

Only OpenAI-compatible APIs are supported at the product contract level.

Typical deployment options:

- OpenAI;
- OpenRouter;
- vLLM-based gateways;
- compatible enterprise AI gateways;
- local or private gateways that expose an OpenAI-compatible API.

### Speech-to-text

STT must support:

- self-hosted deployment;
- open-source runtime path;
- CPU operation.

The bundled default is a local `faster-whisper` runtime.

### Browser extension

The extension must communicate only with `box-api`.

Required extension APIs:

- `POST /api/extension/auth/session`
- `POST /api/extension/auth/exchange`
- `GET /api/extension/config`
- `GET /api/extension/limits`
- `POST /api/extension/uploads/init`
- `PUT /api/extension/uploads/{uploadId}/part`
- `POST /api/extension/uploads/{uploadId}/complete`
- `GET /api/extension/videos`
- `GET /api/extension/videos/{id}`

## Data domains

Core product entities:

- users;
- sessions;
- organizations and memberships;
- videos;
- views and comments;
- folders and tags;
- transcripts and transcript segments;
- chapters;
- render jobs;
- AI scenarios;
- generated documents;
- feature and license flags.

Excluded data domains:

- billing and subscription objects;
- public marketing content;
- newsletter and campaign entities;
- unrelated CMS structures.

## Operational requirements

- long-running jobs must survive restarts;
- uploaded assets and generated outputs must live in customer-controlled storage;
- AI provider configuration must be swappable via endpoint and key settings;
- STT must run locally without depending on a third-party speech API;
- deployment must stay workable for small teams on a single Linux host.

## Success criteria

- a new deployment can be started with a minimal setup flow;
- web and extension flows work against the same backend contract;
- transcripts, chapters, and AI generation work without a managed backend dependency;
- product data remains under customer control;
- the system is understandable and operable by an internal engineering or IT team.
