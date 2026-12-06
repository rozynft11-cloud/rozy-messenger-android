# Rozygram backend

This backend belongs to the existing Rozygram Android repository. It is not a second application.

## Hosted infrastructure

- Supabase project ref: `jdspifgirznhyhcxtkdi`
- Region: Europe (eu-west-1)
- Project status at last check: ACTIVE_HEALTHY
- API base: `https://jdspifgirznhyhcxtkdi.supabase.co`
- Edge API: `https://jdspifgirznhyhcxtkdi.supabase.co/functions/v1/rozygram-api`
- Private media bucket: `rozygram-media`

The database has profiles, conversations (direct/group/channel), members, messages, device tokens, user blocks, reactions, attachment metadata, pinned messages, channel settings and a private push-notification outbox populated by a database trigger. RLS is enabled on all application tables. Realtime publication includes conversations, memberships, messages and reactions.

## Migration source-of-truth status

The live database reports **84 applied migration versions**, and the repository now contains **84 active migration source files**. All 84 source-file version prefixes match the live migration history exactly; there are no missing, extra, or duplicate version prefixes. The 26 historical SQL files that were absent from the repository were reconstructed from their recorded statements in `supabase_migrations.schema_migrations` and restored under their original versions and names. This recovered source text was committed to GitHub without re-executing those migrations against production. Two obsolete, unapplied migration candidates remain isolated in `supabase/archive/unapplied_migrations/`. The read-only regression suite passed against the live database. GitHub Actions clean-database verification passes: all 84 migrations replay into a fresh local Supabase database, the Deno policy tests pass, and the full SQL security-invariant suite passes. The latest verified run is `47660581508` (both `policy-tests` and `clean-database-replay` completed successfully).

## API v1

The Edge Function gateway JWT check is disabled so `/health` can be public. Every `/v1` application route independently requires a Bearer token, validates it with Supabase Auth before database access, and then relies on database RLS.

Send `Authorization: Bearer <access_token>` to application routes.

- `GET /health` — public health check that verifies a live database query and reports whether the Firebase push provider secret is configured (never returns secret values).
- `GET /v1/me`, `PATCH /v1/me` — read/update profile.
- `GET /v1/search?q=<term>` — find users by username/display name (Unicode letters are preserved, including Cyrillic, Arabic and CJK).
- `GET /v1/inbox` — current user's conversations.
- `POST /v1/direct` — open/create direct conversation; JSON: `{"peer_id":"<uuid>"}`.
- `POST /v1/groups` — create group; JSON: `{"title":"...","member_ids":["<uuid>"]}`.
- `POST /v1/channels` — create a channel with the current user as owner.
- `GET /v1/channels/search?q=<term>` — discover public channels (Unicode letters are preserved, including Cyrillic, Arabic and CJK).
- `GET /v1/conversations/members?conversation_id=<uuid>` — list members and roles.
- `POST /v1/conversations/members/add`, `POST /v1/conversations/members/remove`, `POST /v1/conversations/members/role` — group/channel membership and owner-controlled admin roles.
- `POST /v1/invites`, `POST /v1/invites/join`, `POST /v1/invites/revoke` — expiring, use-limited invite links.
- `GET /v1/conversations/settings?conversation_id=<uuid>`, `PATCH /v1/conversations/settings` — read/update group/channel metadata.
- `POST /v1/messages` — send text/media-reference message.
- `GET /v1/conversations/<uuid>/messages?limit=50&before=<ISO timestamp>&before_id=<message uuid>` — fetch stable cursor-paginated conversation history.
- `POST /v1/messages/edit`, `POST /v1/messages/delete` — edit/soft-delete own message.
- `POST /v1/messages/read` — update read position.
- `GET|POST|DELETE /v1/blocks` — list, block and unblock users.
- `GET|POST|DELETE /v1/reactions`, `POST /v1/reactions/remove` — list/add/remove own reactions.
- `GET|POST|DELETE /v1/conversations/<uuid>/pins` — list/pin/unpin (admin/owner).
- `POST /v1/presence` — update last-seen timestamp.
- `POST /v1/devices`, `DELETE /v1/devices?token=<push_token>` — register or unregister the current user's Android/iOS push token; deletion is scoped to the authenticated user. Registration uses conflict-ignore semantics and verifies ownership after insert, so a caller cannot reassign another account's existing token.
- `POST /v1/media/upload-url` — obtain a short-lived signed upload URL after membership and file checks.
- `POST /v1/media/attach` — register uploaded media against a message.
- `GET /v1/media/download-url?path=<storage_path>` — obtain a 5-minute signed download URL.
- `GET /v1/messages/attachments?message_id=<uuid>` — list message attachment metadata.

Media files are stored privately (50 MB per file). Storage paths are scoped to conversation and uploader; reads require an active message or attachment reference, so unreferenced uploads and media from soft-deleted messages are not downloadable. A shared API media-policy module keeps the 50 MiB limit and exact 20-item MIME allowlist aligned with Storage and database constraints, and sanitizes filenames without stripping international letters before writing attachment metadata; empty or fully stripped names receive the safe fallback `file`. The API verifies that the uploaded object exists and that its stored size and MIME metadata match the attachment request before recording it. The attachment metadata table independently enforces the same 50 MiB maximum and the exact Storage MIME allowlist. Signed URLs expire and are not permanent public links.

The API's media, international-search, and bounded JSON request validators have Deno unit tests in `supabase/functions/rozygram-api/*_test.ts`, both internal worker `request-batch_test.ts` files, and the Firebase service-account configuration parser tests (including rejection of custom OAuth token endpoints). GitHub Actions runs those backend-only tests when relevant paths change; the standalone APK workflow is manual-only until the backend and Telegram migration are complete. Run locally with `deno test --deny-net supabase/functions/rozygram-api/media-policy_test.ts supabase/functions/rozygram-api/search-policy_test.ts supabase/functions/rozygram-api/request-json_test.ts supabase/functions/rozygram-api/message-policy_test.ts supabase/functions/rozygram-notifications/request-batch_test.ts supabase/functions/rozygram-notifications/firebase-config_test.ts supabase/functions/rozygram-media-cleanup/request-batch_test.ts`.

## Security

- Application routes validate the access token with Supabase Auth. JSON endpoints reject malformed/non-object payloads and declared request bodies over 256 KB; device registration accepts only explicit `android`/`ios` platforms and bounds push-token length.
- The mobile client must use only the publishable/anon key; never embed a service-role key.
- Row Level Security protects profiles, conversations, members, messages, reactions, attachments, pins, blocks and device tokens.
- Media bucket policies restrict upload/read/delete to conversation members and uploader paths. A database trigger also enforces exact conversation/user/file paths, membership, a per-user 30-upload/minute limit, the 50 MB ceiling and the allowed MIME families even for direct Storage API uploads.
- Direct table updates cannot change conversation membership roles or user IDs; clients can update only `last_read_at`. Attachment metadata and pinned-message rows are immutable to `anon` and `authenticated` table-level UPDATE grants; API/RPC paths handle attach, pin and unpin. Owners cannot leave a group/channel until ownership transfer is implemented.
- API rate-limit RPC accepts only the server's known route buckets and rejects caller-supplied limits above 120 requests per minute. Collection endpoints return bounded pages (50–100 rows for search/reactions/attachments/pins/blocks).
- Group creation caps the final group at 200 total members (including its owner), rejects oversized raw member arrays and deduplicates invitees. Direct admin additions and invite-link joins enforce the same 200-member cap; invite joins serialize on the conversation row to prevent concurrent over-capacity joins.
- Privileged RPC implementations are stored in the `private` schema with fixed empty search paths and explicit `auth.uid()`/role checks. The schema is not exposed to `anon`; authenticated schema usage is retained because the compatibility RPC wrappers run as `SECURITY INVOKER` and must resolve their private implementation calls. The underlying functions still enforce caller identity and authorization, and the public RPC names remain `SECURITY INVOKER` wrappers for the existing mobile client and API. The only remaining security-linter warning is the provider-installed `pg_net` extension metadata being registered in `public`; its actual functions and tables are in `net`, and it is not relocatable, so it was left unchanged to avoid breaking scheduled HTTP jobs.

## Remaining work before Telegram independence

The server-side base is deployed, but this is not yet a complete production replacement for Telegram. The Android app still contains Telegram networking, so the existing Android client has not been fully migrated to the Rozygram backend. Remaining work includes enabling and testing a real SMS OTP provider (recent Auth logs show `phone_provider_disabled`), adding the Firebase service-account JSON as the `FIREBASE_SERVICE_ACCOUNT_JSON` Edge Function secret, wiring the app's Android FCM token lifecycle to the Rozygram push service, integrating the Rozygram Realtime subscription throughout chat screens, migrating remaining message/media paths and running end-to-end tests. Do not remove Telegram networking until all replacement paths have been migrated and verified in the existing app.

The scheduled push dispatcher is deployed and is called every minute by `pg_cron` through `pg_net`. Its worker credential is generated in Supabase Vault and is not stored in source control. The worker currently returns HTTP 200 with `waiting_for_provider_configuration: true` and claims no jobs until the Firebase service-account secret is added. Queued notifications remain pending.

The current Supabase project is provider-hosted infrastructure in the EU region, not a physical server owned/operated by Rozygram. The backend no longer needs Telegram as its messaging data/API service, but still depends on Supabase as infrastructure provider. A move to Rozygram-operated VPS infrastructure requires provisioning a host, DNS/TLS and secure backups; no VPS has been provisioned in this project.

## Push notification dispatch

A private notification outbox is populated by the message-insert trigger. The database worker queue uses row leases, `FOR UPDATE SKIP LOCKED`, bounded retries with exponential backoff and a terminal-failure state. A scheduled `pg_cron` job invokes the deployed `rozygram-notifications` Edge Function every minute through `pg_net`. Its worker credential is generated inside Supabase Vault; only a hash is stored for verification, and the token is not committed to this repository.

The Edge Functions are active (API version 47; notification worker version 9; media cleanup worker version 3) and their schedules are installed. The public API health route was previously verified to return HTTP 200 with the database online; unauthenticated requests to `/v1/me` and unauthenticated requests to both internal workers were verified to return HTTP 401. The latest cron invocation completed successfully; actual push delivery remains unverified because no Firebase service account is configured. Actual FCM delivery remains disabled until the Firebase service-account JSON is added as the Edge Function secret `FIREBASE_SERVICE_ACCOUNT_JSON`. The Firebase configuration files already present in Telegram-specific build modules target the `tmessages2` project and must not be reused for Rozygram; a Rozygram-owned Firebase Android app configuration is still required for client token issuance. Store the entire service-account JSON as a secret in the Supabase Dashboard (Project Settings → Edge Functions → Secrets). Never put it in the Android app or repository. The worker sends a privacy-preserving generic notification and removes tokens that FCM reports as `UNREGISTERED`.

Both internal workers (notification worker v9 and media cleanup worker v3) use a shared, unit-tested streaming parser with a 4 KiB JSON-body ceiling and reject malformed, array, or out-of-range batch requests before claiming or deleting records. The push dispatcher rechecks recipient eligibility at claim time: it skips queued jobs when the source message has been deleted, the recipient is no longer a conversation member, or either participant has blocked the other. The claim query uses the pending-dispatch index and row-level `SKIP LOCKED` leases so overlapping worker invocations do not claim the same job.

Profile usernames and public channel handles now have case-insensitive unique indexes, preventing visually ambiguous duplicates such as `Name` and `name`.

## API rate-limit routing

Nested API endpoints now share the intended allowlisted rate-limit bucket: message edit/delete/read and attachment listing use `/v1/messages`; reaction removal uses `/v1/reactions`; channel search uses `/v1/channels`; invite join/revoke use `/v1/invites`; media upload/attach/download use `/v1/media`; and all conversation subroutes use `/v1/conversations`. This fixes a production issue where the previous path slicing generated unrecognized nested keys and those routes returned a rate-limit service error before reaching their handlers. The route-key resolver has dedicated unit tests and is deployed in API v47.

## Message payload validation

The API validates message payloads before database writes. Text messages require non-empty text and cannot carry a media path; image, video, audio and file messages require a bounded media path and may have an empty caption. Conversation and reply identifiers are validated as UUIDs, and message bodies are capped at 20,000 characters. Message edits also validate the target UUID, string body and 20,000-character ceiling (allowing an empty edit to clear a media caption); delete and read-cursor routes reject malformed UUIDs before invoking database RPCs. The dedicated policy has unit coverage for captionless media, captions, replies, malformed identifiers and oversized values.

## Conversation and messaging write-path hardening

Authenticated clients can no longer insert directly into `conversations` or `conversation_members`, or update `messages` directly. Conversation creation and membership changes are routed through validated RPCs with a 200-member cap, block checks, and serialized administrative changes. Message edits and soft deletes use sender-checked RPCs. Profile timestamp/identity columns are server-owned, conversation metadata no longer exposes the legacy `join_code`, and attachment/pin/reaction policies validate active message and conversation relationships. A database trigger independently verifies uploaded object ownership, conversation/uploader path, stored size and MIME metadata, and the 100-attachment per-message limit, so direct REST inserts cannot bypass the API checks. Message inserts also enforce a 20,000-character body limit, same-conversation active reply targets, and verify that any media object exists, belongs to the sender/conversation, fits the 50 MB limit, and matches its image/video/audio message type. Server-managed insert triggers overwrite client-supplied message, attachment, reaction, profile, device, pin and block timestamps; they prevent clients from forging message creation/deletion/edit times or initial last-seen values. Reaction writes also revalidate active-message membership, ownership and emoji length. Storage upload validation is scoped only to the private Rozygram media bucket, allows trusted service-role maintenance operations, and matches the bucket's exact MIME allowlist; the device platform validator matches the database's Android/iOS constraint. Soft-deleted message content, attachments, reactions, and pins are hidden from read policies.

## Scheduled operational cleanup

A private cleanup function runs daily at 03:17 UTC through `pg_cron`. It removes expired or revoked invite records after 30 days, rate-limit buckets older than 2 days, processed notification records older than 30 days, and terminal failed notification records older than 90 days. The function is in the non-exposed `private` schema; execution is denied to `anon` and `authenticated` and granted only to `service_role` (the scheduled database job runs with its database owner privileges). The cleanup function was manually invoked once after deployment and returned zero deletions, confirming it executed without changing current records.

Write-rate limits are enforced inside database triggers as well as at the API edge, so direct Supabase REST/RPC calls cannot bypass them. Per-user limits cover conversation creation (20/min), invite creation (20/min), adding/joining memberships (30/min), message sends (120/min), attachment registration (30/min), reaction writes (60/min), profile changes (20/min), block changes (30/min), device-token changes (20/min), conversation settings (30/min), pins (60/min), and read-cursor updates (120/min). The service role is exempt for trusted server-side work.

A read-only regression suite lives at `supabase/tests/rozygram_security_invariants.sql`. It asserts RLS coverage, column-level update restrictions, denied direct write privileges, scoped Storage policies, service-role-only maintenance RPCs, non-exposed privileged implementations, fixed search paths, critical integrity/rate-limit triggers, required indexes and active cron jobs. It was executed successfully against the live project after the latest migrations.

## Orphaned media cleanup

A separate `rozygram-media-cleanup` Edge Function is scheduled daily at 04:17 UTC. It deletes only media objects older than **7 days** that are not referenced by any active message or active attachment; media belonging only to soft-deleted messages becomes eligible for cleanup after the same grace period. It authenticates with the same Vault-backed worker credential as the push dispatcher, runs in batches of at most 1000 candidates (100 deletions per Storage request), and is restricted to the service role. A manual test returned HTTP 200 with zero candidates; no files were deleted during the test.

## Phone sign-in provider

The Android session client already requests and verifies Supabase SMS OTP codes in E.164 format. The hosted Auth project's phone provider is not yet enabled; it has returned `phone_provider_disabled`. To activate it, open Authentication → Providers → Phone in the Supabase Dashboard, enable phone authentication, select an SMS provider such as Twilio, and enter that provider's credentials and sender/message-service configuration. Then send a real test OTP to a number you control and verify it before releasing registration. Do not put SMS provider credentials in the mobile client.
