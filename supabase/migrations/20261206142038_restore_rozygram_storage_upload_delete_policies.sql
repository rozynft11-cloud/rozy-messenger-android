-- Restore the Rozygram-specific Storage policies as migration-owned state.
-- Uploads and deletes are restricted to the authenticated uploader within a
-- conversation where the user is currently a member.
drop policy if exists "Rozygram members can upload their own conversation media" on storage.objects;
create policy "Rozygram members can upload their own conversation media"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'rozygram-media'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id::text = (storage.foldername(objects.name))[1]
      and cm.user_id = (select auth.uid())
  )
);

drop policy if exists "Rozygram users can delete their own uploaded media" on storage.objects;
create policy "Rozygram users can delete their own uploaded media"
on storage.objects for delete to authenticated
using (
  bucket_id = 'rozygram-media'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id::text = (storage.foldername(objects.name))[1]
      and cm.user_id = (select auth.uid())
  )
);
