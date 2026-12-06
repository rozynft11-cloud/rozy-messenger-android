-- Keep attachment metadata constraints identical to the private Storage bucket.
-- The bucket rejects files above 50 MiB and accepts only this explicit MIME allowlist.
alter table public.message_attachments
  drop constraint if exists message_attachments_size_bytes_check;

alter table public.message_attachments
  add constraint message_attachments_size_bytes_check
  check (size_bytes > 0 and size_bytes <= 52428800);

alter table public.message_attachments
  add constraint message_attachments_mime_type_check
  check (mime_type = any (array[
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
    'video/mp4',
    'video/webm',
    'audio/mpeg',
    'audio/mp4',
    'audio/ogg',
    'audio/webm',
    'application/pdf',
    'text/plain',
    'application/zip',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/x-zip-compressed',
    'application/octet-stream'
  ]));
