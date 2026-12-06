-- Soft-deleted messages must not leak through direct PostgREST reads.
-- Public-channel discovery remains enabled for active content only.
drop policy if exists "Members and public channel visitors can read messages" on public.messages;
create policy "Members and public channel visitors can read messages" on public.messages for select to authenticated
using(deleted_at is null and (
  private.is_conversation_member(conversation_id)
  or exists(select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
    where c.id=messages.conversation_id and c.kind='channel' and s.is_public=true)
));

drop policy if exists "Members and public channel visitors can view attachments" on public.message_attachments;
create policy "Members and public channel visitors can view attachments" on public.message_attachments for select to authenticated
using(exists(select 1 from public.messages m where m.id=message_attachments.message_id and m.deleted_at is null
  and (private.is_conversation_member(m.conversation_id)
    or exists(select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
      where c.id=m.conversation_id and c.kind='channel' and s.is_public=true))
));

drop policy if exists "Members and public channel visitors can view reactions" on public.message_reactions;
create policy "Members and public channel visitors can view reactions" on public.message_reactions for select to authenticated
using(exists(select 1 from public.messages m where m.id=message_reactions.message_id and m.deleted_at is null
  and (private.is_conversation_member(m.conversation_id)
    or exists(select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
      where c.id=m.conversation_id and c.kind='channel' and s.is_public=true))
));

drop policy if exists "Members and public channel visitors can view pins" on public.pinned_messages;
create policy "Members and public channel visitors can view pins" on public.pinned_messages for select to authenticated
using(private.is_conversation_member(conversation_id) or exists(
  select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
    join public.messages m on m.id=pinned_messages.message_id
  where c.id=pinned_messages.conversation_id and c.kind='channel' and s.is_public=true and m.deleted_at is null
));
