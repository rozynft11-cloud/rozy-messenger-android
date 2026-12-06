create or replace function public.remove_conversation_member(
  target_conversation_id uuid,
  target_user_id uuid
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  current_user_id uuid := auth.uid();
  actor_role text;
  target_role text;
begin
  if current_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.conversations
    where id = target_conversation_id
      and kind in ('group', 'channel')
  ) then
    raise exception 'Members can only be removed from groups or channels';
  end if;

  select role
    into actor_role
  from public.conversation_members
  where conversation_id = target_conversation_id
    and user_id = current_user_id;

  -- SECURITY DEFINER must explicitly reject non-members. A NULL role
  -- must never bypass the admin check through SQL three-valued logic.
  if actor_role is null then
    raise exception 'You are not a member of this conversation'
      using errcode = '42501';
  end if;

  if target_user_id <> current_user_id
     and actor_role not in ('owner', 'admin') then
    raise exception 'Only admins can remove other members'
      using errcode = '42501';
  end if;

  select role
    into target_role
  from public.conversation_members
  where conversation_id = target_conversation_id
    and user_id = target_user_id;

  if target_role is null then
    raise exception 'Member not found';
  end if;

  if target_user_id <> current_user_id and target_role = 'owner' then
    raise exception 'The owner cannot be removed';
  end if;

  -- Ownership transfer is not implemented yet, so never allow a group
  -- owner to leave and strand the conversation without an owner.
  if target_user_id = current_user_id and actor_role = 'owner' then
    raise exception 'Transfer ownership before leaving this conversation';
  end if;

  delete from public.conversation_members
  where conversation_id = target_conversation_id
    and user_id = target_user_id;
end;
$function$;
