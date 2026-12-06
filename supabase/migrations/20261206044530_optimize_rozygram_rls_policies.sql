-- Avoid per-row re-evaluation of auth.uid() in frequently used policies.
drop policy if exists "Users can remove own membership" on public.conversation_members;
create policy "Users can remove own membership"
on public.conversation_members for delete to authenticated
using (user_id = (select auth.uid()));

drop policy if exists "Conversation owners and admins can update conversations" on public.conversations;
create policy "Conversation owners and admins can update conversations"
on public.conversations for update to authenticated
using (
  exists (
    select 1 from public.conversation_members m
    where m.conversation_id = conversations.id
      and m.user_id = (select auth.uid())
      and m.role in ('owner', 'admin')
  )
)
with check (
  exists (
    select 1 from public.conversation_members m
    where m.conversation_id = conversations.id
      and m.user_id = (select auth.uid())
      and m.role in ('owner', 'admin')
  )
);

drop policy if exists "Signed-in users can create conversations" on public.conversations;
create policy "Signed-in users can create conversations"
on public.conversations for insert to authenticated
with check ((select auth.uid()) = created_by);

drop policy if exists "Users can create their own profile" on public.profiles;
create policy "Users can create their own profile"
on public.profiles for insert to authenticated
with check ((select auth.uid()) = id);

drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Users can update their own profile"
on public.profiles for update to authenticated
using ((select auth.uid()) = id)
with check ((select auth.uid()) = id);