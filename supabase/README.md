# Rozygram backend

This backend belongs to the existing Rozygram Android repository. It is not a second application.

## Hosted project

- Supabase project ref: `jdspifgirznhyhcxtkdi`
- Region: Europe (eu-west-1)
- API base: `https://jdspifgirznhyhcxtkdi.supabase.co`
- Edge API: `https://jdspifgirznhyhcxtkdi.supabase.co/functions/v1/rozygram-api`

The database currently contains the Rozygram profile, conversation, membership, message, device-token and blocking tables. Row Level Security is enabled. Private media storage bucket: `rozygram-media`.

## API v1

All endpoints except the health route require a valid Supabase access token:
`Authorization: Bearer <access_token>`.

- `GET /health` — service status (the function gateway itself is configured to require a valid JWT).
- `GET /v1/me` — current user's profile.
- `PATCH /v1/me` — update username, display name and bio.
- `GET /v1/inbox` — current user's conversations.
- `POST /v1/direct` — create/open a direct conversation; JSON: `{"peer_id":"<uuid>"}`.
- `POST /v1/groups` — create a group; JSON: `{"title":"...","member_ids":["<uuid>"]}`.
- `POST /v1/messages` — send a message; JSON includes `conversation_id` and `body`.
- `GET /v1/conversations/<uuid>/messages` — read messages for a conversation.

The API uses the caller's JWT and database RLS; it does not use a service-role key in the mobile client or function code.

## Independence status

This is the first live Rozygram server API layer. The Android client still contains Telegram networking code and has not yet been switched to these endpoints. SMS delivery provider configuration, client-side Supabase authentication, realtime subscriptions, push delivery and complete media migration are still required before the app is independent of Telegram. Do not remove Telegram networking until the replacement paths are implemented and tested in the existing Android app.
