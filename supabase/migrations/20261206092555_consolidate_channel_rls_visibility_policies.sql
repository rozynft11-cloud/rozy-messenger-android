
create index if not exists notification_outbox_recipient_idx on private.notification_outbox(recipient_id);

drop policy if exists "Conversation admins manage settings" on public.conversation_settings;
drop policy if exists "Public channels are discoverable" on public.conversation_settings;
drop policy if exists "Members can view conversation settings" on public.conversation_settings;
create policy "Conversation settings visibility" on public.conversation_settings
for select to authenticated using (private.is_conversation_member(conversation_id) or is_public = true);
create policy "Conversation admins insert settings" on public.conversation_settings
for insert to authenticated with check (
  exists (select 1 from public.conversation_members cm where cm.conversation_id=conversation_settings.conversation_id and cm.user_id=(select auth.uid()) and cm.role in ('owner','admin'))
);
create policy "Conversation admins update settings" on public.conversation_settings
for update to authenticated using (
  exists (select 1 from public.conversation_members cm where cm.conversation_id=conversation_settings.conversation_id and cm.user_id=(select auth.uid()) and cm.role in ('owner','admin'))
) with check (
  exists (select 1 from public.conversation_members cm where cm.conversation_id=conversation_settings.conversation_id and cm.user_id=(select auth.uid()) and cm.role in ('owner','admin'))
);
create policy "Conversation admins delete settings" on public.conversation_settings
for delete to authenticated using (
  exists (select 1 from public.conversation_members cm where cm.conversation_id=conversation_settings.conversation_id and cm.user_id=(select auth.uid()) and cm.role in ('owner','admin'))
);

drop policy if exists "Users can view public channels" on public.conversations;
drop policy if exists "Members and creators can view conversations" on public.conversations;
create policy "Members creators and public channels can view conversations" on public.conversations
for select to authenticated using (
  created_by = (select auth.uid())
  or private.is_conversation_member(id)
  or (kind = 'channel' and exists (
    select 1 from public.conversation_settings s where s.conversation_id=conversations.id and s.is_public=true
  ))
);