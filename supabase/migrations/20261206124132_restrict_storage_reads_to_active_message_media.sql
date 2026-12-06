drop policy if exists "Rozygram members and public channel visitors can read media" on storage.objects;
create policy "Rozygram members and public channel visitors can read media"
on storage.objects for select to authenticated
using(bucket_id='rozygram-media' and (
  exists(select 1 from public.messages m where m.media_path=objects.name and m.deleted_at is null
    and (private.is_conversation_member(m.conversation_id) or exists(
      select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
      where c.id=m.conversation_id and c.kind='channel' and s.is_public=true
    )))
  or exists(select 1 from public.message_attachments a join public.messages m on m.id=a.message_id
    where a.storage_path=objects.name and m.deleted_at is null
    and (private.is_conversation_member(m.conversation_id) or exists(
      select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
      where c.id=m.conversation_id and c.kind='channel' and s.is_public=true
    )))
));

create index if not exists messages_active_media_path_idx
on public.messages(media_path)
where media_path is not null and deleted_at is null;
