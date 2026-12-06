-- Keep the live database policy and fresh installations in sync.
-- A single permissive INSERT policy performs the block check together with
-- the normal sender and conversation-membership checks.

drop policy if exists "Direct messages are blocked when either user blocked the other"
  on public.messages;
drop policy if exists "Members can send messages as themselves"
  on public.messages;

create policy "Members can send messages as themselves"
on public.messages
for insert
to authenticated
with check (
  sender_id = (select auth.uid())
  and private.is_conversation_member(conversation_id)
  and not exists (
    select 1
    from public.conversations c
    join public.conversation_members peer
      on peer.conversation_id = c.id
     and peer.user_id <> (select auth.uid())
    join public.user_blocks b
      on (
        (b.blocker_id = (select auth.uid()) and b.blocked_id = peer.user_id)
        or
        (b.blocker_id = peer.user_id and b.blocked_id = (select auth.uid()))
      )
    where c.id = messages.conversation_id
      and c.kind = 'direct'
  )
);
