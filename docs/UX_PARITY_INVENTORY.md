# Qreata UX Parity Inventory

This document inventories the current Qreata product as the parity baseline for `qreata-box`.

## 1. App router screens and sections

### Public and shared surfaces

- `/` — landing page: [app/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/page.tsx)
- `/pricing` — pricing and plan selection: [app/pricing/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/pricing/page.tsx)
- `/blog` — blog listing: [app/blog/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/blog/page.tsx)
- `/blog/[slug]` — blog article page: [app/blog/[slug]/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/blog/[slug]/page.tsx)
- `/solutions` — solutions listing: [app/solutions/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/solutions/page.tsx)
- `/solutions/[slug]` — solution detail page: [app/solutions/[slug]/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/solutions/[slug]/page.tsx)
- `/privacy-policy` — privacy page: [app/privacy-policy/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/privacy-policy/page.tsx)
- `/terms-of-service` — terms page: [app/terms-of-service/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/terms-of-service/page.tsx)
- `/share/[videoId]` — public or semi-public video share page: [app/share/[videoId]/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/share/[videoId]/page.tsx)
- `/embed/[videoId]` — embedded video player surface: [app/embed/[videoId]/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/embed/[videoId]/page.tsx)

### Auth surfaces

- `/auth` — sign in / sign up surface: [app/auth/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/page.tsx)
- `/auth/reset-password` — password reset: [app/auth/reset-password/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/reset-password/page.tsx)
- `/auth/verify` — auth verification page: [app/auth/verify/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/verify/page.tsx)
- `/auth/extension-login` — extension-to-web session handoff page: [app/auth/extension-login/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/extension-login/page.tsx)

### Auth route handlers

- `/auth/callback` — auth callback handler: [app/auth/callback/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/callback/route.ts)

### Authenticated product surfaces

- `/dashboard` — authenticated dashboard: [app/dashboard/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/dashboard/page.tsx)
- `/my-videos` — video library and management: [app/my-videos/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/my-videos/page.tsx)
- `/edit/[videoId]` — video editor: [app/edit/[videoId]/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/edit/[videoId]/page.tsx)
- `/scenarios` — AI scenarios management: [app/scenarios/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/scenarios/page.tsx)
- `/account` — account settings and profile: [app/account/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/account/page.tsx)

### Admin surfaces currently present in SaaS

These exist in the source product but are not target box scope:

- `/admin` — admin home: [app/admin/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/page.tsx)
- `/admin/blog` — blog admin: [app/admin/blog/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/blog/page.tsx)
- `/admin/categories` — blog category admin: [app/admin/categories/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/categories/page.tsx)
- `/admin/tags` — blog tag admin: [app/admin/tags/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/tags/page.tsx)
- `/admin/newsletter` — newsletter admin: [app/admin/newsletter/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/newsletter/page.tsx)
- `/admin/product-pages` — product page config admin: [app/admin/product-pages/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/product-pages/page.tsx)

### Layouts relevant to route grouping

- root layout: [app/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/layout.tsx)
- dashboard layout: [app/dashboard/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/dashboard/layout.tsx)
- my-videos layout: [app/my-videos/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/my-videos/layout.tsx)
- edit layout: [app/edit/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/edit/layout.tsx)
- share layout: [app/share/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/share/layout.tsx)
- embed layout: [app/embed/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/embed/layout.tsx)
- account layout: [app/account/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/account/layout.tsx)
- scenarios layout: [app/scenarios/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/scenarios/layout.tsx)
- admin layout: [app/admin/layout.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/admin/layout.tsx)

## 2. API routes and current responsibility

### AI

- `GET/POST /api/ai/documents` — list and create generated documents tied to videos/scenarios: [app/api/ai/documents/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/ai/documents/route.ts)
- `PATCH/DELETE /api/ai/documents/[id]` — update or delete generated document: [app/api/ai/documents/[id]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/ai/documents/[id]/route.ts)
- `POST /api/ai/generate` — SSE AI generation from transcript and scenario: [app/api/ai/generate/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/ai/generate/route.ts)
- `GET/POST /api/ai/scenarios` — list built-in and custom scenarios, create custom scenario: [app/api/ai/scenarios/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/ai/scenarios/route.ts)
- `PUT/DELETE /api/ai/scenarios/[id]` — update or delete custom scenario: [app/api/ai/scenarios/[id]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/ai/scenarios/[id]/route.ts)

### User lifecycle and auth

- `POST /api/anonymous/convert` — convert anonymous user into regular account: [app/api/anonymous/convert/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/anonymous/convert/route.ts)
- `POST /api/auth/extension-session` — validate extension tokens and issue one-time login code: [app/api/auth/extension-session/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/auth/extension-session/route.ts)
- `POST /api/auth/exchange-extension-code` — exchange one-time code back into session tokens: [app/api/auth/exchange-extension-code/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/auth/exchange-extension-code/route.ts)
- `POST /api/auth/send-email` — auth email webhook / delivery path: [app/api/auth/send-email/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/auth/send-email/route.ts)

### Video library and media

- `PATCH/DELETE /api/videos/[videoId]` — update title/folder/tags or delete video and storage objects: [app/api/videos/[videoId]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/route.ts)
- `GET /api/videos/[videoId]/stream` — return playable video URL / stream indirection: [app/api/videos/[videoId]/stream/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/stream/route.ts)
- `GET/PUT/DELETE /api/videos/[videoId]/edit-state` — editor state persistence: [app/api/videos/[videoId]/edit-state/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/edit-state/route.ts)
- `GET/POST /api/videos/[videoId]/transcript` — fetch transcript or trigger transcript generation: [app/api/videos/[videoId]/transcript/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/transcript/route.ts)
- `GET/POST /api/videos/[videoId]/chapters` — fetch or generate chapters: [app/api/videos/[videoId]/chapters/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/chapters/route.ts)
- `POST /api/videos/[videoId]/ensure-compatible` — ensure editor/playback-compatible optimized version exists: [app/api/videos/[videoId]/ensure-compatible/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/[videoId]/ensure-compatible/route.ts)
- `POST /api/videos/thumbnail` — upload and assign thumbnail: [app/api/videos/thumbnail/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/thumbnail/route.ts)
- `POST /api/videos/optimize` — webhook-driven optimization flow after upload: [app/api/videos/optimize/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/optimize/route.ts)
- `POST /api/videos/render` — create render job and start background rendering: [app/api/videos/render/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/render/route.ts)
- `GET /api/videos/render/[jobId]` — render job status polling: [app/api/videos/render/[jobId]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/videos/render/[jobId]/route.ts)

### Video organization metadata

- `GET/POST /api/video-folders` — list and create folders: [app/api/video-folders/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/video-folders/route.ts)
- `DELETE /api/video-folders/[folderId]` — delete folder: [app/api/video-folders/[folderId]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/video-folders/[folderId]/route.ts)
- `GET/POST /api/video-tags` — list and create tags: [app/api/video-tags/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/video-tags/route.ts)

### Views and analytics

- `POST /api/views/record` — unique view recording for authenticated or anonymous viewers: [app/api/views/record/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/views/record/route.ts)
- `GET /api/views/stats` — aggregated stats for owner: [app/api/views/stats/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/views/stats/route.ts)
- `GET /api/views/viewers` — viewer-level analytics listing: [app/api/views/viewers/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/views/viewers/route.ts)
- `GET /api/dashboard/stats` — dashboard statistics: [app/api/dashboard/stats/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/dashboard/stats/route.ts)

### Extension-facing

- `GET /api/extension/limits` — resolve recording limits based on anonymous/user/trial/plan state: [app/api/extension/limits/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/extension/limits/route.ts)

### Trial and subscription flows present in SaaS

These exist in source, but payment parts are out of box scope:

- `GET /api/subscriptions` — current subscription summary: [app/api/subscriptions/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/subscriptions/route.ts)
- `POST /api/subscriptions/cancel` — cancel subscription: [app/api/subscriptions/cancel/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/subscriptions/cancel/route.ts)
- `POST /api/subscriptions/add-seats` — seat purchase flow: [app/api/subscriptions/add-seats/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/subscriptions/add-seats/route.ts)
- `POST /api/subscriptions/renew` — recurring renewal job: [app/api/subscriptions/renew/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/subscriptions/renew/route.ts)
- `POST /api/payments/create` — payment creation: [app/api/payments/create/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/payments/create/route.ts)
- `POST /api/webhooks/yookassa` — payment webhook handling: [app/api/webhooks/yookassa/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/webhooks/yookassa/route.ts)
- `POST /api/trial/activate` — activate trial access: [app/api/trial/activate/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/trial/activate/route.ts)
- `GET/POST /api/cron/normalize-subscriptions` — normalize subscription state: [app/api/cron/normalize-subscriptions/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/cron/normalize-subscriptions/route.ts)

### Content/blog/newsletter APIs present in SaaS but excluded from box scope

- `GET /api/blog/categories`: [app/api/blog/categories/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/blog/categories/route.ts)
- `GET /api/blog/posts`: [app/api/blog/posts/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/blog/posts/route.ts)
- `GET /api/blog/posts/[slug]`: [app/api/blog/posts/[slug]/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/blog/posts/[slug]/route.ts)
- `GET /api/blog/tags`: [app/api/blog/tags/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/blog/tags/route.ts)
- `GET/POST /api/newsletter/campaigns`: [app/api/newsletter/campaigns/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/newsletter/campaigns/route.ts)
- `POST /api/newsletter/subscribe`: [app/api/newsletter/subscribe/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/newsletter/subscribe/route.ts)
- `GET /api/newsletter/subscribers`: [app/api/newsletter/subscribers/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/newsletter/subscribers/route.ts)
- `GET/POST/DELETE /api/newsletter/templates`: [app/api/newsletter/templates/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/newsletter/templates/route.ts)
- `GET /api/newsletter/unsubscribe`: [app/api/newsletter/unsubscribe/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/newsletter/unsubscribe/route.ts)

### Maintenance

- `GET /api/cron/cleanup-anonymous` — cleanup anonymous users/assets: [app/api/cron/cleanup-anonymous/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/cron/cleanup-anonymous/route.ts)

## 3. Key domain entities and tables from Supabase migrations

### Core media and collaboration

- `videos` — uploaded video metadata: [supabase/migrations/001_initial_schema.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/001_initial_schema.sql)
- `video_comments` — timestamped comments: [supabase/migrations/001_initial_schema.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/001_initial_schema.sql)
- `video_views` — per-view records: [supabase/migrations/001_initial_schema.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/001_initial_schema.sql)
- `videos.thumbnail_path` — thumbnail metadata added later: [supabase/migrations/005_video_thumbnail.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/005_video_thumbnail.sql)
- `videos.optimized` and optimization-related fields: [supabase/migrations/006_video_optimization.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/006_video_optimization.sql), [supabase/migrations/018_optimize_retries.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/018_optimize_retries.sql)
- `videos.edit_state`, `videos.background`, editor-related fields: [supabase/migrations/016_video_edit_state.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/016_video_edit_state.sql)
- `render_jobs` — asynchronous render tracking: [supabase/migrations/014_render_jobs.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/014_render_jobs.sql)
- `video_folders` — personal folders: [supabase/migrations/025_video_folders_tags.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/025_video_folders_tags.sql)
- `video_tags` — personal tags: [supabase/migrations/025_video_folders_tags.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/025_video_folders_tags.sql)
- `video_tag_assignments` — tags on videos: [supabase/migrations/025_video_folders_tags.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/025_video_folders_tags.sql)
- `video_folders.parent_id` and tree support: [supabase/migrations/026_video_folders_tree.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/026_video_folders_tree.sql)

### Transcript, chapters, AI

- `transcripts` — transcript job/state: [supabase/migrations/007_transcripts.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/007_transcripts.sql)
- `transcript_segments` — transcript timeline segments: [supabase/migrations/007_transcripts.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/007_transcripts.sql)
- `generation_scenarios` — built-in and user AI scenarios: [supabase/migrations/008_ai_generation.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/008_ai_generation.sql), [supabase/migrations/013_update_ai_model.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/013_update_ai_model.sql)
- `generated_documents` — AI output documents: [supabase/migrations/008_ai_generation.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/008_ai_generation.sql), [supabase/migrations/015_document_visibility_custom.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/015_document_visibility_custom.sql)
- `video_chapters` — chapter timeline and labels: [supabase/migrations/023_video_chapters.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/023_video_chapters.sql)

### Identity, profile, organizations

- `profiles` — app-level user profile fields: [supabase/migrations/004_profiles_table.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/004_profiles_table.sql), [supabase/migrations/012_trial_period.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/012_trial_period.sql), [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `organizations` — organization/workspace root: [supabase/migrations/010_organizations.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/010_organizations.sql)
- `organization_members` — org membership and roles: [supabase/migrations/010_organizations.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/010_organizations.sql)
- `organization_invites` — invite lifecycle: [supabase/migrations/010_organizations.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/010_organizations.sql)
- `organization_subscriptions` — SaaS org billing object, source-only: [supabase/migrations/010_organizations.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/010_organizations.sql)
- `organization_role` enum: [supabase/migrations/010_organizations.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/010_organizations.sql)

### Feature access and flags

- `feature_flags` — feature definitions: [supabase/migrations/017_feature_flags.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/017_feature_flags.sql)
- `feature_flag_users` — per-user flag access: [supabase/migrations/017_feature_flags.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/017_feature_flags.sql)

### SaaS billing entities present in source but excluded from box scope

- `plans`: [supabase/migrations/002_subscription_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/002_subscription_system.sql), [supabase/migrations/009_ai_enabled_plans.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/009_ai_enabled_plans.sql)
- `subscriptions`: [supabase/migrations/002_subscription_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/002_subscription_system.sql), [supabase/migrations/011_subscription_seats.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/011_subscription_seats.sql)
- `payment_methods`: [supabase/migrations/002_subscription_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/002_subscription_system.sql)
- `payments`: [supabase/migrations/002_subscription_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/002_subscription_system.sql)
- `user_usage`: [supabase/migrations/002_subscription_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/002_subscription_system.sql)

### Content entities present in source but excluded from box scope

- `blog_categories`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `blog_posts`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `blog_tags`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `blog_post_tags`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `blog_images`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql)
- `product_page_configs`: [supabase/migrations/019_content_system.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/019_content_system.sql), [supabase/migrations/021_add_product_pages.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/021_add_product_pages.sql)
- `newsletter_subscribers`: [supabase/migrations/022_newsletter_subscribers.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/022_newsletter_subscribers.sql)
- `newsletter_campaigns`: [supabase/migrations/022_newsletter_subscribers.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/022_newsletter_subscribers.sql)
- `email_templates`: [supabase/migrations/024_email_templates.sql](/Users/evgeny/Desktop/Проекты%20разработка/qreata/supabase/migrations/024_email_templates.sql)

## 4. Integration points with qreata-chrome-extension

### Extension codebase anchors

- runtime config with hardcoded base URLs: [src/config.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/config.ts)
- direct Supabase auth client: [src/auth/supabase.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/auth/supabase.ts)
- direct video storage/rest client: [src/video/videoService.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/video/videoService.ts)
- limits check against web app domain: [src/limits/limitsService.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/limits/limitsService.ts)
- background orchestration and Qreata page opening flow: [src/background.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/background.ts)
- recording/upload surfaces: [capture/capture.js](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/capture/capture.js), [camera-studio/camera-studio.js](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/camera-studio/camera-studio.js)

### Current integration points and exchanged data

- Extension auth against Supabase Auth endpoints
  Files: [src/auth/supabase.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/auth/supabase.ts)
  Exchange: email/password, anonymous auth, access token, refresh token, current user payload.

- Extension direct video metadata creation in Supabase REST
  Files: [src/video/videoService.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/video/videoService.ts)
  Exchange: `filename`, `original_filename`, `file_size`, `mime_type`, `duration`, `status`, `user_id`.

- Extension direct video upload to Supabase Storage
  Files: [src/video/videoService.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/video/videoService.ts), [capture/capture.js](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/capture/capture.js), [camera-studio/camera-studio.js](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/camera-studio/camera-studio.js)
  Exchange: `supabaseUrl`, `anonKey`, bearer `accessToken`, `userId`, upload path, resumable upload URL, final object path.

- Extension check of recording limits through Qreata web app
  Files: [src/limits/limitsService.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/limits/limitsService.ts), [app/api/extension/limits/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/extension/limits/route.ts)
  Exchange: access token in `Authorization`, response with `allowed`, `plan`, `limits`, `usage`, optional `trial`.

- Extension session handoff into web app
  Files: [src/background.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-chrome-extension/screen-recorder-extension/src/background.ts), [app/api/auth/extension-session/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/auth/extension-session/route.ts), [app/api/auth/exchange-extension-code/route.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/api/auth/exchange-extension-code/route.ts), [app/auth/extension-login/page.tsx](/Users/evgeny/Desktop/Проекты%20разработка/qreata/app/auth/extension-login/page.tsx)
  Exchange:
  - extension sends `access_token`, `refresh_token`
  - backend validates token and returns one-time `code`
  - web page exchanges `code` back into `access_token`, `refresh_token`
  - web client sets session and redirects to product page

### Required parity-preserving rewrite in box

- Keep the extension UX and flows.
- Replace all direct Supabase calls with `box-api` endpoints.
- Replace hardcoded domains with build/runtime enterprise config.

