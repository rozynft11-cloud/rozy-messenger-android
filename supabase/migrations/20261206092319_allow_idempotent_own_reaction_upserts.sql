
drop policy if exists "Users can update own reactions" on public.message_reactions;
create policy "Users can update own reactions" on public.message_reactions
for update to authenticated using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));