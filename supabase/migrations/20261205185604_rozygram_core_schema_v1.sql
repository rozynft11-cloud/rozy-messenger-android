-- Rozygram initial schema: profiles, conversations, members, messages
create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique,
  display_name text not null default '',
  avatar_url text,
  bio text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint username_format check (username is null or username ~ '^[A-Za-z0-9_]{3,30}$')
);

create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  kind text not null default 'direct' check (kind in ('direct','group','channel')),
  title text,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  joined_at timestamptz not null default now(),
  last_read_at timestamptz,
  primary key (conversation_id, user_id)
);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete restrict,
  body text not null default '',
  message_type text not null default 'text' check (message_type in ('text','image','video','file','system')),
  media_path text,
  reply_to uuid references public.messages(id) on delete set null,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  constraint message_content_present check (length(body) > 0 or media_path is not null or message_type = 'system')
);

create index conversation_members_user_idx on public.conversation_members(user_id, conversation_id);
create index messages_conversation_created_idx on public.messages(conversation_id, created_at desc);
create index messages_sender_idx on public.messages(sender_id, created_at desc);

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;

create policy "Profiles are visible to signed-in users"
on public.profiles for select to authenticated using (true);
create policy "Users can create their own profile"
on public.profiles for insert to authenticated with check (auth.uid() = id);
create policy "Users can update their own profile"
on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

create policy "Members can view conversations"
on public.conversations for select to authenticated
using (exists (select 1 from public.conversation_members m where m.conversation_id = id and m.user_id = auth.uid()));
create policy "Signed-in users can create conversations"
on public.conversations for insert to authenticated with check (auth.uid() = created_by);
create policy "Conversation owners and admins can update conversations"
on public.conversations for update to authenticated
using (exists (select 1 from public.conversation_members m where m.conversation_id = id and m.user_id = auth.uid() and m.role in ('owner','admin')))
with check (exists (select 1 from public.conversation_members m where m.conversation_id = id and m.user_id = auth.uid() and m.role in ('owner','admin')));

create policy "Members can view conversation membership"
on public.conversation_members for select to authenticated
using (exists (select 1 from public.conversation_members mine where mine.conversation_id = conversation_id and mine.user_id = auth.uid()));
create policy "Users can join as themselves"
on public.conversation_members for insert to authenticated
with check (user_id = auth.uid() and exists (select 1 from public.conversations c where c.id = conversation_id and c.created_by = auth.uid()));
create policy "Users can leave or update own membership"
on public.conversation_members for update to authenticated
using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "Users can remove own membership"
on public.conversation_members for delete to authenticated
using (user_id = auth.uid());

create policy "Members can read messages"
on public.messages for select to authenticated
using (exists (select 1 from public.conversation_members m where m.conversation_id = conversation_id and m.user_id = auth.uid()));
create policy "Members can send messages as themselves"
on public.messages for insert to authenticated
with check (sender_id = auth.uid() and exists (select 1 from public.conversation_members m where m.conversation_id = conversation_id and m.user_id = auth.uid()));
create policy "Senders can edit their own messages"
on public.messages for update to authenticated
using (sender_id = auth.uid()) with check (sender_id = auth.uid());

-- Create a profile automatically when a new auth user signs up.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, username, display_name)
  values (
    new.id,
    nullif(new.raw_user_meta_data ->> 'username', ''),
    coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), split_part(coalesce(new.email, ''), '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();