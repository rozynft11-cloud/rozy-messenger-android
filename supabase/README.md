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

## API v1

The Edge Function gateway allows the health route to be called without a JWT. Every application route independently validates the caller's Supabase access token using Auth and then relies on database RLS.

Send `Authorization: Bearer <access_token>` to application routes.

- `GET /health` — public service health.
- `GET /v1/me`, `PATCH /v1/me` — read/update profile.
- `GET /v1/search?q=<term>` — find users by username/display name.
- `GET /v1/inbox` — current user's conversations.
- `POST /v1/direct` — open/create direct conversation; JSON: `{"peer_id":"<uuid>"}`.
- `POST /v1/groups` — create group; JSON: `{"title":"...","member_ids":["<uuid>"]}`.
- `POST /v1/channels` — create a channel with the current user as owner.
- `GET /v1/channels/search?q=<term>` — discover public channels.
- `GET /v1/conversations/members?conversation_id=<uuid>` — list members and roles.
- `POST /v1/conversations/members/add`, `POST /v1/conversations/members/remove`, `POST /v1/conversations/members/role` — group/channel membership and owner-controlled admin roles.
- `POST /v1/invites`, `POST /v1/invites/join`, `POST /v1/invites/revoke` — expiring, use-limited invite links.
- `GET /v1/conversations/settings?conversation_id=<uuid>`, `PATCH /v1/conversations/settings` — read/update group/channel metadata.
- `POST /v1/messages` — send text/media-reference message.
- `GET /v1/conversations/<uuid>/messages?limit=50&before=<ISO timestamp>` — fetch paginated conversation history.
- `POST /v1/messages/edit`, `POST /v1/messages/delete` — edit/soft-delete own message.
- `POST /v1/messages/read` — update read position.
- `GET|POST|DELETE /v1/blocks` — list, block and unblock users.
- `GET|POST /v1/reactions`, `POST /v1/reactions/remove` — list/add/remove own reactions.
- `GET|POST|DELETE /v1/conversations/<uuid>/pins` — list/pin/unpin (admin/owner).
- `POST /v1/presence` — update last-seen timestamp.
- `POST /v1/devices` — register Android/iOS push token.
- `POST /v1/media/upload-url` — obtain a short-lived signed upload URL after membership and file checks.
- `POST /v1/media/attach` — register uploaded media against a message.
- `GET /v1/media/download-url?path=<storage_path>` — obtain a 5-minute signed download URL.
- `GET /v1/messages/attachments?message_id=<uuid>` — list message attachment metadata.

Media files are stored privately (50 MB per file). Storage paths are scoped to conversation and uploader. Signed URLs expire and are not permanent public links.

## Security

- Application routes validate the access token with Supabase Auth.
- The mobile client must use only the publishable/anon key; never embed a service-role key.
- Row Level Security protects profiles, conversations, members, messages, reactions, attachments, pins, blocks and device tokens.
- Media bucket policies restrict upload/read/delete to conversation members and uploader paths.
- Anonymous execution of privileged channel RPCs is revoked. The advisor still flags the authenticated-only SECURITY DEFINER RPCs for review; each checks `auth.uid()`, has a fixed search path and enforces role/membership checks. Re-run the advisor after each migration.

## Remaining work before Telegram independence

This is a live Rozygram backend foundation, not yet a complete production replacement for Telegram. The Android app still contains Telegram networking and has not been migrated to these endpoints. Still required: configure and test an SMS OTP provider (current project logs show `phone_provider_disabled`), integrate Supabase Auth in the existing Android app, implement a push worker using real FCM/APNs credentials, wire client-side realtime subscriptions, migrate every Android message/media path, implement invite links/advanced channel moderation and test at scale. Do not remove Telegram networking until all replacement paths have been migrated and verified in the existing app.

The current Supabase project is provider-hosted infrastructure in the EU region, not a physical server owned/operated by Rozygram. It removes Telegram as the messaging backend once the client is migrated, but remains dependent on Supabase as infrastructure provider.

## Push notification dispatch

A private notification outbox is populated by the message-insert trigger. The database worker queue uses row leases, `FOR UPDATE SKIP LOCKED`, bounded retries with exponential backoff and a terminal-failure state. A scheduled `pg_cron` job invokes the deployed `rozygram-notifications` Edge Function every minute through `pg_net`. Its worker credential is generated inside Supabase Vault; only a hash is stored for verification, and the token is not committed to this repository.

The Edge Function is active and the schedule is installed. Actual FCM delivery remains disabled until the Firebase service-account JSON is added as the Edge Function secret `FIREBASE_SERVICE_ACCOUNT_JSON`. Store the entire service-account JSON as a secret in the Supabase Dashboard (Project Settings → Edge Functions → Secrets). Never put it in the Android app or repository. The worker sends a privacy-preserving generic notification and removes tokens that FCM reports as `UNREGISTERED`.

## Phone sign-in provider

The Android session client already requests and verifies Supabase SMS OTP codes in E.164 format. The hosted Auth project's phone provider is not yet enabled; it has returned `phone_provider_disabled`. To activate it, open Authentication → Providers → Phone in the Supabase Dashboard, enable phone authentication, select an SMS provider such as Twilio, and enter that provider's credentials and sender/message-service configuration. Then send a real test OTP to a number you control and verify it before releasing registration. Do not put SMS provider credentials in the mobile client.
