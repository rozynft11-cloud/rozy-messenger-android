create or replace function private.validate_rozygram_attachment_insert()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare
  current_user_id uuid:=auth.uid();
  message_conversation_id uuid;
  message_sender_id uuid;
  message_deleted_at timestamptz;
  actual_size bigint;
  actual_mime text;
  attachment_count integer;
  path_parts text[];
begin
  if current_user_id is null or new.uploaded_by is distinct from current_user_id then raise exception 'Authentication required or uploader mismatch' using errcode='42501'; end if;
  if new.message_id is null or new.storage_path is null or new.file_name is null or btrim(new.file_name)='' or char_length(new.file_name)>255
     or new.mime_type is null or char_length(new.mime_type)>120 or new.size_bytes is null or new.size_bytes<1 or new.size_bytes>52428800 then
    raise exception 'Invalid attachment metadata' using errcode='22023';
  end if;
  if position('/' in new.file_name)>0 or position(chr(92) in new.file_name)>0 then raise exception 'Invalid attachment file name' using errcode='22023'; end if;
  if (new.width is not null and (new.width<1 or new.width>20000)) or (new.height is not null and (new.height<1 or new.height>20000))
     or (new.duration_ms is not null and (new.duration_ms<0 or new.duration_ms>86400000)) then raise exception 'Invalid attachment dimensions or duration' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(new.message_id::text,0));
  select m.conversation_id,m.sender_id,m.deleted_at into message_conversation_id,message_sender_id,message_deleted_at from public.messages m where m.id=new.message_id;
  if not found or message_sender_id is distinct from current_user_id or message_deleted_at is not null or not private.is_conversation_member(message_conversation_id) then
    raise exception 'Message not found, not owned, deleted or inaccessible' using errcode='42501';
  end if;
  path_parts:=storage.foldername(new.storage_path);
  if coalesce(array_length(path_parts,1),0)<>2 or path_parts[1]<>message_conversation_id::text or path_parts[2]<>current_user_id::text then
    raise exception 'Attachment storage path does not match conversation and uploader' using errcode='42501';
  end if;
  select nullif(o.metadata->>'size','')::bigint,lower(coalesce(o.metadata->>'mimetype',o.metadata->>'contentType',''))
    into actual_size,actual_mime
  from storage.objects o where o.bucket_id='rozygram-media' and o.name=new.storage_path and o.is_delete_marker is not true limit 1;
  if actual_size is null or actual_size<>new.size_bytes then raise exception 'Stored object size does not match attachment metadata' using errcode='22023'; end if;
  if actual_mime='' or actual_mime<>lower(new.mime_type) then raise exception 'Stored object MIME type does not match attachment metadata' using errcode='22023'; end if;
  select count(*) into attachment_count from public.message_attachments a where a.message_id=new.message_id;
  if attachment_count>=100 then raise exception 'A message can have at most 100 attachments' using errcode='22023'; end if;
  return new;
end;
$function$;
revoke all on function private.validate_rozygram_attachment_insert() from public,anon,authenticated;
drop trigger if exists validate_rozygram_attachment_before_insert on public.message_attachments;
create trigger validate_rozygram_attachment_before_insert before insert on public.message_attachments
for each row execute function private.validate_rozygram_attachment_insert();
