insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'rozygram-media',
  'rozygram-media',
  false,
  20971520,
  array['image/jpeg','image/png','image/webp','image/gif','video/mp4','audio/mp4','audio/mpeg','audio/ogg','audio/webm','application/pdf']
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Rozygram members can upload their own conversation media" on storage.objects;

create policy "Rozygram members can upload their own conversation media"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'rozygram-media'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id::text = (storage.foldername(name))[1]
      and cm.user_id = (select auth.uid())
  )
);

drop policy if exists "Rozygram conversation members can read media" on storage.objects;

create policy "Rozygram conversation members can read media"
on storage.objects for select to authenticated
using (
  bucket_id = 'rozygram-media'
  and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id::text = (storage.foldername(name))[1]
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
    where cm.conversation_id::text = (storage.foldername(name))[1]
      and cm.user_id = (select auth.uid())
  )
);
