-- Automatically create a Rozygram profile for every new Supabase Auth account.
create or replace function private.handle_new_rozygram_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(
      nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
      nullif(btrim(new.phone), ''),
      ''
    )
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_rozygram_auth_user_created on auth.users;
create trigger on_rozygram_auth_user_created
after insert on auth.users
for each row execute function private.handle_new_rozygram_user();

-- Keep the hot message and membership lookups efficient as the app grows.
create index if not exists messages_conversation_created_idx
  on public.messages (conversation_id, created_at desc)
  where deleted_at is null;
create index if not exists conversation_members_user_joined_idx
  on public.conversation_members (user_id, joined_at desc);
create index if not exists profiles_username_search_idx
  on public.profiles (lower(username) text_pattern_ops)
  where username is not null;

-- Enable database change events for the native Rozygram client.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'messages'
  ) then
    alter publication supabase_realtime add table public.messages;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'conversation_members'
  ) then
    alter publication supabase_realtime add table public.conversation_members;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'conversations'
  ) then
    alter publication supabase_realtime add table public.conversations;
  end if;
end $$;

alter table public.messages replica identity full;
alter table public.conversation_members replica identity full;