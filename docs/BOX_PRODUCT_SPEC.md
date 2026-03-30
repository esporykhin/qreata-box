# Qreata Box Product Specification

## 1. Product intent

`qreata-box` is a self-hosted Qreata edition that preserves current product behavior and user experience while replacing the current SaaS-centric architecture with explicit services, durable background processing, customer-owned infrastructure, and enterprise-friendly integration boundaries.

## 2. Hard constraints

- UX parity with the current product is a first-order requirement.
- The box edition is a separate product and a separate repository.
- Payment providers are out of scope.
- Newsletter/blog/content CMS are out of scope.
- Public marketing pages are out of scope.
- LLM integration must be OpenAI-compatible only.
- STT must have a self-hosted open-source path with CPU operation support.
- The Chrome extension must be shipped as part of the box offering.

## 3. Box scope

### Included

- user auth and sessions
- organization/workspace model
- video upload and storage
- video browsing, folders, tags
- share pages
- embedded playback
- video edit state and render pipeline
- transcript and chapters
- AI scenarios and generated documents
- extension auth and upload flows
- admin/system setup
- audit and observability foundations
- licensing and edition flags

### Excluded

- payment flows
- subscription billing providers
- marketing site
- blog/content platform
- newsletter management
- public growth pages

## 4. UX parity rule

The target is not “similar UI.” The target is “same product behavior, same route model, same mental model, same user-facing workflow,” unless a change is necessary to support self-hosted deployment.

That means:

- same page topology
- same core editor and media flows
- same sharing model
- same extension-driven recording model
- same AI scenario/document model

Allowed changes:

- admin/system setup surfaces
- enterprise auth/setup flows
- storage/processing internals
- implementation-specific diagnostics

## 5. Current product inventory

Detailed source inventory is in [UX_PARITY_INVENTORY.md](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/docs/UX_PARITY_INVENTORY.md).

That inventory is the source of truth for:

- page parity
- API parity
- data model migration
- extension integration parity

## 6. Target architecture

## 6.1 Services

### `apps/web`

Responsibilities:

- browser UI
- route rendering
- authenticated dashboard flows
- share/embed flows
- editor UI
- admin setup UI

Rules:

- no direct DB access
- no direct storage access
- no direct third-party AI/STT access
- all business operations go through `apps/api`

### `apps/api`

Responsibilities:

- auth/session APIs
- video library APIs
- share/embed APIs
- extension APIs
- render/transcript orchestration
- org/user/role management
- AI generation APIs
- admin/system APIs
- signed upload/download orchestration

Rules:

- owns public API contract
- owns auth and authorization decisions
- talks to Postgres, storage, queue, and adapters through infrastructure layer

### `apps/worker`

Responsibilities:

- video optimization jobs
- compatibility conversion jobs
- render jobs
- transcript jobs
- chapter generation jobs
- maintenance jobs

Rules:

- durable queue only
- explicit retry policies
- progress state persisted in DB
- cancellation and failure states modeled explicitly

## 6.2 Core infrastructure

- PostgreSQL
- Redis
- S3-compatible object storage or MinIO
- API service
- Web service
- Worker service
- reverse proxy/ingress

## 6.3 Core abstractions

- `IdentityProvider`
- `StorageProvider`
- `QueueProvider`
- `LlmProvider`
- `TranscriptionProvider`
- `LicenseProvider`

## 7. Provider strategy

## 7.1 LLM

Single supported contract:

- OpenAI-compatible chat/completions style API

Supported deployment patterns:

- OpenAI
- OpenRouter
- vLLM gateway
- Ollama behind a compatible proxy
- TGI-compatible proxy behind an OpenAI-compatible facade
- any enterprise gateway implementing the same contract

Product rule:

- application code knows only the OpenAI-compatible adapter contract
- vendor-specific behavior must not leak into use cases or UI

## 7.2 STT

Required characteristics:

- self-hosted
- open-source path
- CPU-friendly baseline

Reference implementation path:

- Parakeet or a compatible CPU-usable runtime

Product rule:

- STT integration is adapter-based
- the system should allow replacing the reference runtime without changing product flows

## 8. Extension strategy

Current extension talks directly to Supabase and current Qreata domains. That is not acceptable for the box product.

### Required change

Extension must talk only to `box-api`.

### Required APIs

- `POST /api/extension/auth/session`
- `POST /api/extension/auth/exchange`
- `GET /api/extension/config`
- `GET /api/extension/limits`
- `POST /api/extension/uploads/init`
- `PUT /api/extension/uploads/{uploadId}/part`
- `POST /api/extension/uploads/{uploadId}/complete`
- `GET /api/extension/videos`
- `GET /api/extension/videos/{id}`

### Packaging

- enterprise build flavor
- environment-driven base URLs
- managed Chrome Enterprise deployment documentation
- version compatibility policy between extension and backend

## 9. Data model migration

### Box core entities

- users
- sessions
- organizations
- organization_members
- organization_invites
- videos
- video_views
- video_comments
- video_folders
- video_tags
- video_tag_assignments
- render_jobs
- transcripts
- transcript_segments
- video_chapters
- generation_scenarios
- generated_documents
- feature_flags
- feature_flag_users
- profiles or user_profiles equivalent

### Box-excluded entities

- plans
- subscriptions
- payment_methods
- payments
- user_usage in its SaaS billing meaning
- blog_categories
- blog_posts
- blog_tags
- blog_post_tags
- blog_images
- product_page_configs
- newsletter_subscribers
- newsletter_campaigns
- email_templates

Note:

Some excluded entities may still inspire admin-side configuration models, but they are not box product scope.

## 10. API migration principle

The current product uses Supabase as both persistence layer and public application backend. `qreata-box` must reverse this.

New rule:

- public clients talk to `box-api`
- `box-api` owns the canonical product contract
- DB/storage/provider details are internal

## 11. Delivery phases

### Phase 1

- finalize architecture and parity inventory
- create box workspace
- define contracts and domain interfaces
- define deploy baseline

### Phase 2

- implement auth/session layer
- implement video library APIs
- implement storage orchestration
- implement extension auth/config contract

### Phase 3

- implement render/optimize/transcript workers
- implement AI scenario/document flows
- implement admin setup surfaces

### Phase 4

- connect extension enterprise build
- complete parity testing
- harden install/upgrade path

## 12. Success criteria

- current primary routes have a mapped box route and implementation owner
- extension can authenticate and upload without direct Supabase knowledge
- long-running jobs survive restarts
- storage is customer-owned
- AI provider can be swapped by endpoint/config only
- STT runs self-hosted on CPU baseline

