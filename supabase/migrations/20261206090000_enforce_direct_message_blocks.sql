create policy "Users can view block relationships involving themselves"
on public.user_blocks
for select
to authenticated
using (
  (select auth.uid()) = blocker_id
  or (select auth.uid()) = blocked_id
);

create policy "Direct messages are blocked when either user blocked the other"
on public.messages
as restrictive
for insert
to authenticated
with check (
  not exists (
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
