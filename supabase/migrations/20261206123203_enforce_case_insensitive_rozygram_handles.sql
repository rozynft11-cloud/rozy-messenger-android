-- Usernames and public channel handles are case-insensitive identifiers.
-- Existing duplicates were checked before adding these unique indexes.
create unique index if not exists profiles_username_lower_uidx
  on public.profiles (lower(username))
  where username is not null;

create unique index if not exists conversation_settings_public_username_lower_uidx
  on public.conversation_settings (lower(public_username))
  where public_username is not null;
