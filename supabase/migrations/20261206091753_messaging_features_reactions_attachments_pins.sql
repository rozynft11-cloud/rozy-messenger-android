
create table if not exists public.message_reactions (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  emoji text not null check (char_length(emoji) between 1 and 32),
  created_at timestamptz not null default now(),
  primary key (message_id, user_id, emoji)
);
create index if not exists message_reactions_user_idx on public.message_reactions(user_id);

create table if not exists public.message_attachments (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  uploaded_by uuid not null references auth.users(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime_type text not null,
  size_bytes bigint not null check (size_bytes > 0 and size_bytes <= 104857600),
  width integer,
  height integer,
  duration_ms integer,
  created_at timestamptz not null default now()
);
create index if not exists message_attachments_message_idx on public.message_attachments(message_id);

create table if not exists public.pinned_messages (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  message_id uuid not null references public.messages(id) on delete cascade,
  pinned_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (conversation_id, message_id)
);
create index if not exists pinned_messages_conversation_idx on public.pinned_messages(conversation_id, created_at desc);

alter table public.message_reactions enable row level security;
alter table public.message_attachments enable row level security;
alter table public.pinned_messages enable row level security;

drop policy if exists "Members can view message reactions" on public.message_reactions;
create policy "Members can view message reactions" on public.message_reactions
for select to authenticated using (
  exists (select 1 from public.messages m where m.id = message_id and private.is_conversation_member(m.conversation_id))
);
drop policy if exists "Members can add own reactions" on public.message_reactions;
create policy "Members can add own reactions" on public.message_reactions
for insert to authenticated with check (
  user_id = (select auth.uid()) and
  exists (select 1 from public.messages m where m.id = message_id and m.deleted_at is null and private.is_conversation_member(m.conversation_id))
);
drop policy if exists "Users can remove own reactions" on public.message_reactions;
create policy "Users can remove own reactions" on public.message_reactions
for delete to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Members can view message attachments" on public.message_attachments;
create policy "Members can view message attachments" on public.message_attachments
for select to authenticated using (
  exists (select 1 from public.messages m where m.id = message_id and private.is_conversation_member(m.conversation_id))
);
drop policy if exists "Members can attach to own messages" on public.message_attachments;
create policy "Members can attach to own messages" on public.message_attachments
for insert to authenticated with check (
  uploaded_by = (select auth.uid()) and
  exists (select 1 from public.messages m where m.id = message_id and m.sender_id = (select auth.uid()) and private.is_conversation_member(m.conversation_id))
);
drop policy if exists "Users can delete own attachments" on public.message_attachments;
create policy "Users can delete own attachments" on public.message_attachments
for delete to authenticated using (uploaded_by = (select auth.uid()));

drop policy if exists "Members can view pinned messages" on public.pinned_messages;
create policy "Members can view pinned messages" on public.pinned_messages
for select to authenticated using (private.is_conversation_member(conversation_id));
drop policy if exists "Admins can pin messages" on public.pinned_messages;
create policy "Admins can pin messages" on public.pinned_messages
for insert to authenticated with check (
  pinned_by = (select auth.uid()) and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = pinned_messages.conversation_id
      and cm.user_id = (select auth.uid()) and cm.role in ('owner','admin')
  )
);
drop policy if exists "Admins can unpin messages" on public.pinned_messages;
create policy "Admins can unpin messages" on public.pinned_messages
for delete to authenticated using (
  exists (select 1 from public.conversation_members cm
    where cm.conversation_id = pinned_messages.conversation_id
      and cm.user_id = (select auth.uid()) and cm.role in ('owner','admin'))
);

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'message_reactions'
  ) then
    alter publication supabase_realtime add table public.message_reactions;
  end if;
end $$;