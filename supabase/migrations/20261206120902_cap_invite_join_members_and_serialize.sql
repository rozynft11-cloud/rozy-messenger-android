create or replace function public.join_conversation_invite(invite text)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  current_user_id uuid := auth.uid();
  target_id uuid;
  creator_id uuid;
  uses integer;
  max_allowed integer;
  expires timestamptz;
  revoked timestamptz;
  target_kind text;
  member_count integer;
begin
  if current_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if invite is null or length(invite) < 16 or length(invite) > 128 then
    raise exception 'Invite is invalid or expired';
  end if;

  select conversation_id, created_by, use_count, max_uses, expires_at, revoked_at
    into target_id, creator_id, uses, max_allowed, expires, revoked
  from private.conversation_invites
  where invite_code = invite
  for update;

  if target_id is null or revoked is not null
     or (expires is not null and expires <= now())
     or uses >= max_allowed then
    raise exception 'Invite is invalid or expired';
  end if;

  -- Serialize all invite joins against the conversation row so the 200-member
  -- cap cannot be bypassed by simultaneous joins using different invite codes.
  select kind into target_kind
  from public.conversations
  where id = target_id
  for update;

  if target_kind is null or target_kind not in ('group', 'channel') then
    raise exception 'Invite is invalid or expired';
  end if;

  if exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = current_user_id and b.blocked_id = creator_id)
       or (b.blocker_id = creator_id and b.blocked_id = current_user_id)
  ) then
    raise exception 'Invite unavailable';
  end if;

  if exists (
    select 1 from public.conversation_members
    where conversation_id = target_id and user_id = current_user_id
  ) then
    return target_id;
  end if;

  select count(*) into member_count
  from public.conversation_members
  where conversation_id = target_id;

  if member_count >= 200 then
    raise exception 'Conversation member limit reached (200)';
  end if;

  insert into public.conversation_members(conversation_id, user_id, role)
  values (target_id, current_user_id, 'member');

  update private.conversation_invites
  set use_count = use_count + 1
  where invite_code = invite;

  return target_id;
end;
$function$;

revoke all on function public.join_conversation_invite(text) from public, anon;
grant execute on function public.join_conversation_invite(text) to authenticated;
