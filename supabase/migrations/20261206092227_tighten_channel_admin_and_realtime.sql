
create or replace function public.add_conversation_member(target_conversation_id uuid, new_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists (select 1 from public.conversations where id=target_conversation_id and kind in ('group','channel')) then
    raise exception 'Members can only be added to groups or channels';
  end if;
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
  if not exists (select 1 from public.conversations where id=target_conversation_id and kind in ('group','channel')) then
    raise exception 'Members can only be removed from groups or channels';
  end if;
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
  if not exists (select 1 from public.conversations where id=target_conversation_id and kind in ('group','channel')) then
    raise exception 'Only groups and channels have these settings';
  end if;
  if not exists (select 1 from public.conversation_members where conversation_id=target_conversation_id and user_id=current_user_id and role in ('owner','admin')) then
    raise exception 'Only admins can update channel settings' using errcode='42501';
  end if;
  if new_title is not null then
    update public.conversations set title=left(btrim(new_title),100) where id=target_conversation_id;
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

do $$
declare t text;
begin
  foreach t in array array['message_attachments','pinned_messages','conversation_settings'] loop
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I',t);
    end if;
  end loop;
end $$;