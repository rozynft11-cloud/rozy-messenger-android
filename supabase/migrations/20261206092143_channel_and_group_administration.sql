
create table if not exists public.conversation_settings (
  conversation_id uuid primary key references public.conversations(id) on delete cascade,
  description text not null default '' check (char_length(description) <= 1024),
  public_username text unique,
  is_public boolean not null default false,
  join_code text not null default replace(gen_random_uuid()::text, '-', ''),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint channel_username_format check (public_username is null or public_username ~ '^[A-Za-z0-9_]{5,32}$')
);
create index if not exists conversation_settings_public_idx on public.conversation_settings(is_public, public_username) where is_public;

alter table public.conversation_settings enable row level security;
drop policy if exists "Members can view conversation settings" on public.conversation_settings;
create policy "Members can view conversation settings" on public.conversation_settings
for select to authenticated using (private.is_conversation_member(conversation_id));
drop policy if exists "Conversation admins manage settings" on public.conversation_settings;
create policy "Conversation admins manage settings" on public.conversation_settings
for all to authenticated using (
  exists (select 1 from public.conversation_members cm where cm.conversation_id = conversation_settings.conversation_id
    and cm.user_id = (select auth.uid()) and cm.role in ('owner','admin'))
) with check (
  exists (select 1 from public.conversation_members cm where cm.conversation_id = conversation_settings.conversation_id
    and cm.user_id = (select auth.uid()) and cm.role in ('owner','admin'))
);

create or replace function public.create_channel(channel_title text, channel_description text default '')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  new_id uuid;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if channel_title is null or length(btrim(channel_title)) not between 1 and 100 then
    raise exception 'Channel title must be between 1 and 100 characters';
  end if;
  insert into public.conversations(kind,title,created_by) values('channel',btrim(channel_title),current_user_id)
  returning id into new_id;
  insert into public.conversation_members(conversation_id,user_id,role) values(new_id,current_user_id,'owner');
  insert into public.conversation_settings(conversation_id,description) values(new_id,left(coalesce(channel_description,''),1024));
  return new_id;
end;
$$;

create or replace function public.add_conversation_member(target_conversation_id uuid, new_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists (select 1 from public.conversation_members where conversation_id=target_conversation_id and user_id=current_user_id and role in ('owner','admin')) then
    raise exception 'Only conversation admins can add members' using errcode='42501';
  end if;
  if not exists (select 1 from public.profiles where id=new_member_id) then raise exception 'User not found'; end if;
  if exists (select 1 from public.user_blocks b where (b.blocker_id=current_user_id and b.blocked_id=new_member_id) or (b.blocker_id=new_member_id and b.blocked_id=current_user_id)) then
    raise exception 'This user is unavailable';
  end if;
  insert into public.conversation_members(conversation_id,user_id,role)
  values(target_conversation_id,new_member_id,'member') on conflict do nothing;
end;
$$;

create or replace function public.remove_conversation_member(target_conversation_id uuid, target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid(); actor_role text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select role into actor_role from public.conversation_members
    where conversation_id=target_conversation_id and user_id=current_user_id;
  if target_user_id <> current_user_id and actor_role not in ('owner','admin') then
    raise exception 'Only admins can remove other members' using errcode='42501';
  end if;
  if target_user_id <> current_user_id and exists (
    select 1 from public.conversation_members where conversation_id=target_conversation_id and user_id=target_user_id and role='owner'
  ) then raise exception 'The owner cannot be removed'; end if;
  delete from public.conversation_members where conversation_id=target_conversation_id and user_id=target_user_id;
  if not found then raise exception 'Member not found'; end if;
end;
$$;

create or replace function public.update_conversation_settings(
  target_conversation_id uuid, new_title text default null,
  new_description text default null, new_public_username text default null,
  new_is_public boolean default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists (select 1 from public.conversation_members where conversation_id=target_conversation_id and user_id=current_user_id and role in ('owner','admin')) then
    raise exception 'Only admins can update channel settings' using errcode='42501';
  end if;
  if new_title is not null then
    update public.conversations set title=left(btrim(new_title),100)
    where id=target_conversation_id and kind in ('group','channel');
  end if;
  insert into public.conversation_settings(conversation_id,description,public_username,is_public)
  values(target_conversation_id,coalesce(new_description,''),nullif(btrim(new_public_username),''),coalesce(new_is_public,false))
  on conflict(conversation_id) do update set
    description=coalesce(new_description,public.conversation_settings.description),
    public_username=case when new_public_username is null then public.conversation_settings.public_username else nullif(btrim(new_public_username),'') end,
    is_public=coalesce(new_is_public,public.conversation_settings.is_public),
    updated_at=now();
end;
$$;

grant execute on function public.create_channel(text,text) to authenticated;
grant execute on function public.add_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.remove_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.update_conversation_settings(uuid,text,text,text,boolean) to authenticated;