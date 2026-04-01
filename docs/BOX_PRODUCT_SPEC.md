# Qreata Box Product Specification

## Product Overview

`qreata-box` is a self-hosted video platform for teams that need screen recording, video collaboration, transcription, and AI documents on their own infrastructure.

The product is designed for company deployments with a simple operating model:

- browser-based web application;
- private Chrome extension for recording and uploads;
- local speech-to-text runtime;
- integration with an OpenAI-compatible AI provider;
- customer-controlled data and runtime.

## Product Goals

- give teams an internal tool for screen recording and video sharing;
- provide transcripts, chapters, and AI documents without relying on a managed external backend;
- support on-prem, VPS, and similar deployment models with full customer control;
- make installation, updates, and operations as simple as possible.

## Core Capabilities

The product includes:

- user authentication and sessions;
- video upload, storage, streaming, and playback;
- folders, tags, and library organization;
- public and embeddable share pages;
- edit state and render pipeline;
- transcript and chapter generation;
- AI scenarios and generated documents;
- recording and upload flows through the extension;
- administrative and deployment settings;
- licensing and edition controls.

Out of scope:

- payments and billing;
- marketing site and public growth pages;
- newsletter or blog platform features;
- unrelated CMS and publishing features.

## Product Architecture

### `apps/web`

Responsibilities:

- product UI;
- authenticated workspace flows;
- share and embed surfaces;
- editor and document interfaces;
- admin and setup surfaces.

Rules:

- browser clients must not talk directly to the database;
- browser clients must not talk directly to object storage;
- all business operations go through `apps/api`.

### `apps/api`

Responsibilities:

- auth and session API;
- video library and share API;
- extension-facing API;
- orchestration for transcripts, chapters, and render;
- AI generation API;
- admin and system API.

Rules:

- owns the public API contract of the product;
- makes authentication and authorization decisions;
- isolates storage, provider, and infrastructure details from clients.

### `apps/worker`

Responsibilities:

- long-running media and AI jobs;
- transcript and chapter jobs;
- render and maintenance jobs.

Rules:

- durable background processing only;
- explicit retry and failure-state handling;
- persisted progress state.

## Deployment Model

Recommended deployment shape:

- reverse proxy;
- web service;
- API service;
- STT service;
- persistent volume for runtime data;
- persistent volume for STT model cache.

Reference infrastructure:

- Docker Compose for single-node deployment;
- VPS or on-prem Linux host operated by the customer;
- OpenAI-compatible LLM endpoint;
- self-hosted CPU-friendly STT runtime.

## Integration Rules

### AI Provider

At the product contract level, only OpenAI-compatible APIs are supported.

Typical options:

- OpenAI;
- OpenRouter;
- vLLM-based gateways;
- enterprise AI gateways with a compatible API;
- local or private gateways with an OpenAI-compatible interface.

### Speech-to-Text

STT must support:

- self-hosted deployment;
- an open-source runtime path;
- CPU execution.

The built-in default is a local `faster-whisper` runtime.

### Browser Extension

The extension must talk only to `box-api`.

Required extension API endpoints:

- `POST /api/extension/auth/session`
- `POST /api/extension/auth/exchange`
- `GET /api/extension/config`
- `GET /api/extension/limits`
- `POST /api/extension/uploads/init`
- `PUT /api/extension/uploads/{uploadId}/part`
- `POST /api/extension/uploads/{uploadId}/complete`
- `GET /api/extension/videos`
- `GET /api/extension/videos/{id}`

## Product Data

Primary entities:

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

Excluded domains:

- billing and subscription objects;
- public marketing content;
- newsletter and campaign entities;
- unrelated CMS structures.

## Operational Requirements

- long-running jobs must survive restarts;
- uploaded files and generated outputs must stay in customer-controlled storage;
- the AI provider must be switchable through endpoint and key settings only;
- STT must run locally without dependency on a third-party speech API;
- deployment must remain manageable for a small team on a single Linux host.

## Success Criteria

- a new deployment can be launched through a minimal setup flow;
- web and extension flows work on top of one backend contract;
- transcripts, chapters, and AI generation work without a managed external backend;
- product data stays under customer control;
- the system can be understood and maintained by an internal engineering or IT team.
