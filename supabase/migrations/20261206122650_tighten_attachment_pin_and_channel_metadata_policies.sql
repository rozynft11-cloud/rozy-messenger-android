revoke select on public.conversation_settings from authenticated;
grant select(conversation_id,description,public_username,is_public,created_at,updated_at) on public.conversation_settings to authenticated;

drop policy if exists "Members can attach to own messages" on public.message_attachments;
create policy "Members can attach to own messages" on public.message_attachments for insert to authenticated
with check(uploaded_by=(select auth.uid()) and exists(
  select 1 from public.messages m where m.id=message_attachments.message_id and m.sender_id=(select auth.uid())
    and m.deleted_at is null and private.is_conversation_member(m.conversation_id)
));

drop policy if exists "Admins can pin messages" on public.pinned_messages;
create policy "Admins can pin messages" on public.pinned_messages for insert to authenticated
with check(pinned_by=(select auth.uid())
  and exists(select 1 from public.conversation_members cm where cm.conversation_id=pinned_messages.conversation_id and cm.user_id=(select auth.uid()) and cm.role in ('owner','admin'))
  and exists(select 1 from public.messages m where m.id=pinned_messages.message_id and m.conversation_id=pinned_messages.conversation_id and m.deleted_at is null)
);

drop policy if exists "Members and public channel visitors can view pins" on public.pinned_messages;
create policy "Members and public channel visitors can view pins" on public.pinned_messages for select to authenticated
using(exists(
  select 1 from public.messages m where m.id=pinned_messages.message_id and m.conversation_id=pinned_messages.conversation_id and m.deleted_at is null
  and (private.is_conversation_member(pinned_messages.conversation_id) or exists(
    select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
    where c.id=pinned_messages.conversation_id and c.kind='channel' and s.is_public=true
  ))
));
