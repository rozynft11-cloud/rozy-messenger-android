create or replace function public.add_conversation_member(
  target_conversation_id uuid,
  new_member_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  current_user_id uuid := auth.uid();
  conversation_kind text;
  member_count integer;
begin
  if current_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if new_member_id is null then
    raise exception 'A member is required';
  end if;

  select c.kind into conversation_kind
  from public.conversations c
  where c.id = target_conversation_id
  for update;

  if conversation_kind is null or conversation_kind not in ('group', 'channel') then
    raise exception 'Members can only be added to groups or channels';
  end if;

  if not exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = target_conversation_id
      and cm.user_id = current_user_id
      and cm.role in ('owner', 'admin')
  ) then
    raise exception 'Only conversation admins can add members'
      using errcode = '42501';
  end if;

  if not exists (select 1 from public.profiles p where p.id = new_member_id) then
    raise exception 'User not found';
  end if;

  if exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = current_user_id and b.blocked_id = new_member_id)
       or (b.blocker_id = new_member_id and b.blocked_id = current_user_id)
  ) then
    raise exception 'This user is unavailable';
  end if;

  if exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = target_conversation_id
      and cm.user_id = new_member_id
  ) then
    return;
  end if;

  select count(*) into member_count
  from public.conversation_members cm
  where cm.conversation_id = target_conversation_id;

  if member_count >= 200 then
    raise exception 'Conversation member limit reached (200)';
  end if;

  insert into public.conversation_members(conversation_id, user_id, role)
  values (target_conversation_id, new_member_id, 'member')
  on conflict do nothing;
end;
$function$;
