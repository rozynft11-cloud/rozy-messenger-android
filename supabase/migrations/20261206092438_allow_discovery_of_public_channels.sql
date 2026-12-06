
drop policy if exists "Public channels are discoverable" on public.conversation_settings;
create policy "Public channels are discoverable" on public.conversation_settings
for select to authenticated using (is_public = true);
drop policy if exists "Users can view public channels" on public.conversations;
create policy "Users can view public channels" on public.conversations
for select to authenticated using (
  kind = 'channel' and exists (
    select 1 from public.conversation_settings s
    where s.conversation_id = conversations.id and s.is_public = true
  )
);