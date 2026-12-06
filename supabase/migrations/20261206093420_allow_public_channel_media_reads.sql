
drop policy if exists "Rozygram conversation members can read media" on storage.objects;
create policy "Rozygram members and public channel visitors can read media" on storage.objects
for select to authenticated using (
  bucket_id = 'rozygram-media'
  and (
    exists (
      select 1 from public.conversation_members cm
      where cm.conversation_id::text = (storage.foldername(objects.name))[1]
        and cm.user_id = (select auth.uid())
    )
    or exists (
      select 1 from public.conversations c
      join public.conversation_settings s on s.conversation_id=c.id
      where c.id::text = (storage.foldername(objects.name))[1]
        and c.kind='channel' and s.is_public=true
    )
  )
);