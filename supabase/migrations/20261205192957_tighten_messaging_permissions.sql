
-- A creator may read a conversation before the first membership row is inserted.
drop policy if exists "Members can view conversations" on public.conversations;
create policy "Members and creators can view conversations"
on public.conversations
for select
to authenticated
using (
  created_by = (select auth.uid())
  or private.is_conversation_member(id)
);

-- Only the creator may seed memberships; invited users enter as ordinary members.
drop policy if exists "Users can join as themselves" on public.conversation_members;
create policy "Conversation creators can add initial members"
on public.conversation_members
for insert
to authenticated
with check (
  exists (
    select 1
    from public.conversations c
    where c.id = conversation_id
      and c.created_by = (select auth.uid())
  )
  and (
    (user_id = (select auth.uid()) and role = 'owner')
    or
    (user_id <> (select auth.uid()) and role = 'member')
  )
);

-- Membership role cannot be changed by clients. They may only update their read cursor.
drop policy if exists "Users can leave or update own membership" on public.conversation_members;
create policy "Users can update own read position"
on public.conversation_members
for update
to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

revoke update on table public.conversation_members from authenticated;
grant update (last_read_at) on table public.conversation_members to authenticated;

-- Message edits cannot move a message into another conversation or change its sender.
drop policy if exists "Senders can edit their own messages" on public.messages;
create policy "Members can edit their own messages"
on public.messages
for update
to authenticated
using (
  sender_id = (select auth.uid())
  and private.is_conversation_member(conversation_id)
)
with check (
  sender_id = (select auth.uid())
  and private.is_conversation_member(conversation_id)
);

revoke update on table public.messages from authenticated;
grant update (body, edited_at, deleted_at) on public.messages to authenticated;

-- Conversation metadata updates are limited to title and updated_at.
revoke update on table public.conversations from authenticated;
grant update (title, updated_at) on public.conversations to authenticated;

-- The RPC runs with the caller's privileges and is constrained by the policies above.
create or replace function public.create_conversation(
  p_kind text,
  p_title text,
  p_member_ids uuid[]
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_member_ids uuid[];
  v_conversation_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if p_kind is null or p_kind not in ('direct', 'group', 'channel') then
    raise exception 'Invalid conversation kind' using errcode = '22023';
  end if;

  select array_agg(distinct member_id)
    into v_member_ids
  from unnest(coalesce(p_member_ids, array[]::uuid[])) as input(member_id)
  where member_id is not null;

  if v_member_ids is null or cardinality(v_member_ids) = 0 then
    raise exception 'At least one member is required' using errcode = '22023';
  end if;

  if cardinality(v_member_ids) > 100 then
    raise exception 'A conversation can have at most 100 initial members' using errcode = '22023';
  end if;

  if not (v_user_id = any(v_member_ids)) then
    raise exception 'The creator must be included in the member list' using errcode = '22023';
  end if;

  if p_kind = 'direct' and cardinality(v_member_ids) <> 2 then
    raise exception 'A direct conversation must have exactly two members' using errcode = '22023';
  end if;

  if p_kind = 'group' and cardinality(v_member_ids) < 2 then
    raise exception 'A group must have at least two members' using errcode = '22023';
  end if;

  insert into public.conversations (kind, title, created_by)
  values (
    p_kind,
    nullif(btrim(coalesce(p_title, '')), ''),
    v_user_id
  )
  returning id into v_conversation_id;

  insert into public.conversation_members (conversation_id, user_id, role)
  select
    v_conversation_id,
    member_id,
    case when member_id = v_user_id then 'owner' else 'member' end
  from unnest(v_member_ids) as members(member_id);

  return v_conversation_id;
end;
$function$;

revoke all on function public.create_conversation(text, text, uuid[]) from public;
revoke all on function public.create_conversation(text, text, uuid[]) from anon;
revoke all on function public.create_conversation(text, text, uuid[]) from authenticated;
grant execute on function public.create_conversation(text, text, uuid[]) to authenticated;