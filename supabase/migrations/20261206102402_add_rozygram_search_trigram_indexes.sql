-- Trigram indexes support the substring profile and public-channel searches
-- used by the Rozygram API (/v1/search and /v1/channels/search).

create extension if not exists pg_trgm with schema extensions;

create index if not exists profiles_username_trgm_idx
  on public.profiles using gin (username extensions.gin_trgm_ops)
  where username is not null;

create index if not exists profiles_display_name_trgm_idx
  on public.profiles using gin (display_name extensions.gin_trgm_ops);

create index if not exists conversation_settings_public_username_trgm_idx
  on public.conversation_settings using gin (public_username extensions.gin_trgm_ops)
  where is_public = true and public_username is not null;

create index if not exists conversation_settings_public_description_trgm_idx
  on public.conversation_settings using gin (description extensions.gin_trgm_ops)
  where is_public = true;
