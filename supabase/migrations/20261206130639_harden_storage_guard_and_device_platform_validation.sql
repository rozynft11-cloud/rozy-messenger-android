create or replace function private.set_rozygram_server_managed_fields()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if tg_table_name='messages' then
    new.created_at:=now(); new.edited_at:=null; new.deleted_at:=null;
    if new.id is null then new.id:=gen_random_uuid(); end if;
  elsif tg_table_name='message_attachments' then
    new.created_at:=now(); if new.id is null then new.id:=gen_random_uuid(); end if;
  elsif tg_table_name='message_reactions' then new.created_at:=now();
  elsif tg_table_name='profiles' then new.created_at:=now(); new.updated_at:=now(); new.last_seen_at:=null;
  elsif tg_table_name='device_tokens' then
    new.created_at:=now(); new.updated_at:=now();
    if length(new.token)<10 or length(new.token)>4096 then raise exception 'Invalid push token length' using errcode='22023'; end if;
    if new.platform not in ('android','ios') then raise exception 'Unsupported device platform' using errcode='22023'; end if;
  end if;
  return new;
end;
$function$;
create or replace function private.enforce_rozygram_storage_upload()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); path_parts text[]; object_size bigint; object_mime text;
begin
  if new.bucket_id<>'rozygram-media' then return new; end if;
  if auth.role() is distinct from 'service_role' then
    if current_user_id is null then raise exception 'Authenticated upload required' using errcode='42501'; end if;
    path_parts:=storage.foldername(new.name);
    if coalesce(array_length(path_parts,1),0)<>2 or path_parts[2]<>current_user_id::text then raise exception 'Media path must be conversation_id/user_id/file_name' using errcode='42501'; end if;
    if not exists(select 1 from public.conversation_members cm where cm.conversation_id::text=path_parts[1] and cm.user_id=current_user_id) then raise exception 'Conversation membership required for media upload' using errcode='42501'; end if;
    if not private.consume_internal_rate_limit('internal:media_upload',30) then raise exception 'Media upload rate limit exceeded' using errcode='P0001'; end if;
  else
    return new;
  end if;
  object_size:=coalesce(nullif(new.metadata->>'size',''),nullif(new.metadata->>'contentLength',''))::bigint;
  object_mime:=lower(coalesce(new.metadata->>'mimetype',new.metadata->>'contentType',''));
  if object_size is not null and (object_size<1 or object_size>52428800) then raise exception 'Media object exceeds the 50 MB limit' using errcode='22023'; end if;
  if object_mime<>'' and not (object_mime in ('image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm','audio/mpeg','audio/mp4','audio/ogg','audio/webm','application/pdf','text/plain','application/zip','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','application/x-zip-compressed','application/octet-stream')) then
    raise exception 'Unsupported media MIME type' using errcode='22023';
  end if;
  return new;
end;
$function$;
