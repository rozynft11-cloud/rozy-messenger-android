
create table if not exists private.conversation_invites (
  invite_code text primary key default replace(gen_random_uuid()::text,'-',''),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  max_uses integer not null default 100 check (max_uses between 1 and 10000),
  use_count integer not null default 0 check (use_count >= 0),
  expires_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists conversation_invites_conversation_idx on private.conversation_invites(conversation_id);
revoke all on private.conversation_invites from public, anon, authenticated;
grant select,insert,update,delete on private.conversation_invites to service_role;

create or replace function public.create_conversation_invite(
  target_conversation_id uuid, invite_max_uses integer default 100, invite_expires_at timestamptz default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid(); invite text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if invite_max_uses < 1 or invite_max_uses > 10000 then raise exception 'Invalid invite use limit'; end if;
  if invite_expires_at is not null and (invite_expires_at <= now() or invite_expires_at > now() + interval '1 year') then
    raise exception 'Invite expiry must be within the next year';
  end if;
  if not exists (
    select 1 from public.conversation_members cm join public.conversations c on c.id=cm.conversation_id
    where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id
      and cm.role in ('owner','admin') and c.kind in ('group','channel')
  ) then raise exception 'Only group/channel admins can create invites' using errcode='42501'; end if;
  insert into private.conversation_invites(conversation_id,created_by,max_uses,expires_at)
  values(target_conversation_id,current_user_id,invite_max_uses,invite_expires_at)
  returning invite_code into invite;
  return invite;
end;
$$;

create or replace function public.join_conversation_invite(invite text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare current_user_id uuid := auth.uid(); target_id uuid; creator_id uuid; uses integer; max_allowed integer; expires timestamptz; revoked timestamptz;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select conversation_id,created_by,use_count,max_uses,expires_at,revoked_at
    into target_id,creator_id,uses,max_allowed,expires,revoked
  from private.conversation_invites where invite_code=invite for update;
  if target_id is null or revoked is not null or (expires is not null and expires <= now()) or uses >= max_allowed then
    raise exception 'Invite is invalid or expired';
  end if;
  if exists (select 1 from public.user_blocks b where (b.blocker_id=current_user_id and b.blocked_id=creator_id) or (b.blocker_id=creator_id and b.blocked_id=current_user_id)) then
    raise exception 'Invite unavailable';
  end if;
  if not exists (select 1 from public.conversation_members where conversation_id=target_id and user_id=current_user_id) then
    insert into public.conversation_members(conversation_id,user_id,role) values(target_id,current_user_id,'member');
    update private.conversation_invites set use_count=use_count+1 where invite_code=invite;
  end if;
  return target_id;
end;
$$;

create or replace function public.revoke_conversation_invite(invite text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  update private.conversation_invites set revoked_at=now()
  where invite_code=invite and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id=private.conversation_invites.conversation_id
      and cm.user_id=auth.uid() and cm.role in ('owner','admin')
  );
  if not found then raise exception 'Invite not found or permission denied'; end if;
end;
$$;

revoke all on function public.create_conversation_invite(uuid,integer,timestamptz) from public,anon;
revoke all on function public.join_conversation_invite(text) from public,anon;
revoke all on function public.revoke_conversation_invite(text) from public,anon;
grant execute on function public.create_conversation_invite(uuid,integer,timestamptz) to authenticated;
grant execute on function public.join_conversation_invite(text) to authenticated;
grant execute on function public.revoke_conversation_invite(text) to authenticated;