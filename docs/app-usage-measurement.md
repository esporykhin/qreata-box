# Optional Mac app milestones

Implemented 2026-10-31. Source: `qreata-box`; companion endpoint and dashboard live in `qreata-box-sites`. The Release macOS workflow publishes the signed, notarized DMG and Sparkle feed when main is pushed.

Local verification also passed an optimized Release build. A packaged debug app was launched through its real UI; an explicitly synthetic project was covered with Solid fill and exported successfully (H.264, 1280×720, 5 seconds, 163,206 bytes). Its optional measurement was enabled for this controlled test; first-open and export receipts were acknowledged by production, with no pending payloads. Debug events carry `is_test=true`. No real customer recording was used.

- `POST /api/app/events`: strict schema v1, maximum streamed body 1 KiB. No browser Origin accepted, no CORS or cookies. Only three event names, random UUID, new/existing classification, numeric app version, macOS major and test flag.
- The app sends nothing and creates no installation ID until the user opts in. The nonblocking library card and Settings show the purpose, fields, retention and opt-out. No Google SDK or licensing identity is used.
- `app_first_open` is the first consented observed launch. The presence of an existing trial anchor is checked before licensing starts; upgrades are `existing`, not newly installed. This is not a physical installation or person count.
- `first_recording_completed` follows successful capture finalization; `first_export_completed` follows successful exporter completion, never a button press, failed export or cancellation. Only actions while consented are observed.
- Persistent queue: at most three milestones, sequential delivery, 60-second exponential retry up to 15 minutes, plus retry on relaunch. Only HTTP 204 acknowledges. Random UUID + event deduplicates server-side, including lost responses.
- Disabling clears pending events, stops retry, and cannot recall a request already in transit. Already received events expire on the server. Previously acknowledged stages are not re-counted after re-enabling.
- Server stores SHA-256 of the random UUID, never the original ID or IP in the event table. This is a pseudonymous identifier, not a guarantee of anonymity. No account/license join or automatic SEO attribution.
- Retention: delete receipts older than 180 days at ingestion and hourly through `workers/usage-retention.ts`, started independently of email configuration. Database backups/infrastructure request logs follow their own policies.
- Closed `/admin` shows only production receipts in the last 28 days, grouped by new/existing and milestone. Debug builds and explicit `QREATA_MEASUREMENT_TEST=1` are excluded. Dates are receipt dates. The table is a set of counters, not an inferred ordered session funnel.
- Public self-reported events can be forged. Strict validation, idempotency and a single database ingestion budget (120/minute, 2,000/day) limit storage growth; this does not cryptographically verify installs or resist an attacker exhausting the budget. Product recording/export remains usable while delivery fails.

Verification: 18 website tests; full lint/build/editorial checks; 308-URL HTTP audit. Real local POST→Postgres integration passed repeated delivery deduplication, all three milestones, unknown private-field and Origin rejection, test exclusion, 180-day retention and daily rate cap. App: 66 targeted tests (recorder, export and measurement), including no pre-consent network, upgrade classification, persistence/retry, withdrawal during an in-flight request, and successful/failed/cancelled export callbacks.

Website GA4 funnel remains independent: Organic Search session start → installer link click within 30 minutes. The DMG does not automatically carry the browser cookie or search query into the app. Do not divide these installation counters by SEO visits and present the result as attributed activation conversion.
