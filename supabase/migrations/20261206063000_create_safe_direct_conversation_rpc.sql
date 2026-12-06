create or replace function public.create_direct_conversation(peer_id uuid)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  new_conversation_id uuid;
  pair_lock bigint;
begin
  if current_user_id is null then
    raise exception 'Authentication required';
  end if;
  if peer_id is null or peer_id = current_user_id then
    raise exception 'Choose another user';
  end if;
  if not exists (select 1 from public.profiles p where p.id = peer_id) then
    raise exception 'User not found';
  end if;
  if exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = current_user_id and b.blocked_id = peer_id)
       or (b.blocker_id = peer_id and b.blocked_id = current_user_id)
  ) then
    raise exception 'Conversation unavailable';
  end if;

  pair_lock := hashtextextended(
    least(current_user_id::text, peer_id::text) || ':' ||
    greatest(current_user_id::text, peer_id::text), 0
  );
  perform pg_advisory_xact_lock(pair_lock);

  select c.id into new_conversation_id
  from public.conversations c
  join public.conversation_members mine
    on mine.conversation_id = c.id and mine.user_id = current_user_id
  join public.conversation_members peer
    on peer.conversation_id = c.id and peer.user_id = peer_id
  where c.kind = 'direct'
  limit 1;

  if new_conversation_id is not null then
    return new_conversation_id;
  end if;

  insert into public.conversations (kind, created_by)
  values ('direct', current_user_id)
  returning id into new_conversation_id;

  insert into public.conversation_members (conversation_id, user_id, role)
  values
    (new_conversation_id, current_user_id, 'owner'),
    (new_conversation_id, peer_id, 'member');

  return new_conversation_id;
end;
$$;

revoke all on function public.create_direct_conversation(uuid) from public;
grant execute on function public.create_direct_conversation(uuid) to authenticated;
