drop policy if exists "Users manage blocks they created" on public.user_blocks;
drop policy if exists "Users can view block relationships involving themselves" on public.user_blocks;

create policy "Users can view block relationships involving themselves"
on public.user_blocks for select to authenticated
using ((select auth.uid()) = blocker_id or (select auth.uid()) = blocked_id);

create policy "Users can create their own blocks"
on public.user_blocks for insert to authenticated
with check ((select auth.uid()) = blocker_id);

create policy "Users can update their own blocks"
on public.user_blocks for update to authenticated
using ((select auth.uid()) = blocker_id)
with check ((select auth.uid()) = blocker_id);

create policy "Users can delete their own blocks"
on public.user_blocks for delete to authenticated
using ((select auth.uid()) = blocker_id);