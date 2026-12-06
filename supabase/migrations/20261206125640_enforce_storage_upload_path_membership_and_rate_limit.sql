create or replace function private.consume_internal_rate_limit(p_route_key text,p_max_requests integer)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); current_count integer;
begin
  if auth.role() is not distinct from 'service_role' then return true; end if;
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_route_key not in ('internal:conversation_create','internal:invite_create','internal:membership_add','internal:message_send','internal:media_attach','internal:reaction_write','internal:profile_update','internal:block_write','internal:device_write','internal:conversation_settings','internal:pin_write','internal:read_cursor','internal:media_upload')
     or p_max_requests is null or p_max_requests<1 or p_max_requests>120 then raise exception 'Invalid internal rate limit configuration' using errcode='22023'; end if;
  insert into private.api_rate_limits(user_id,route_key,window_start,request_count) values(current_user_id,p_route_key,date_trunc('minute',now()),1)
  on conflict(user_id,route_key,window_start) do update set request_count=private.api_rate_limits.request_count+1 returning request_count into current_count;
  return current_count<=p_max_requests;
end;
$function$;
create or replace function private.enforce_rozygram_storage_upload()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); path_parts text[]; object_size bigint; object_mime text;
begin
  if new.bucket_id<>'rozygram-media' or auth.role() is distinct from 'service_role' then
    if current_user_id is null then raise exception 'Authenticated upload required' using errcode='42501'; end if;
  end if;
  if new.bucket_id<>'rozygram-media' then return new; end if;
  if auth.role() is distinct from 'service_role' then
    path_parts:=storage.foldername(new.name);
    if coalesce(array_length(path_parts,1),0)<>2 or path_parts[2]<>current_user_id::text then raise exception 'Media path must be conversation_id/user_id/file_name' using errcode='42501'; end if;
    if not exists(select 1 from public.conversation_members cm where cm.conversation_id::text=path_parts[1] and cm.user_id=current_user_id) then raise exception 'Conversation membership required for media upload' using errcode='42501'; end if;
    if not private.consume_internal_rate_limit('internal:media_upload',30) then raise exception 'Media upload rate limit exceeded' using errcode='P0001'; end if;
  end if;
  object_size:=coalesce(nullif(new.metadata->>'size',''),nullif(new.metadata->>'contentLength',''))::bigint;
  object_mime:=lower(coalesce(new.metadata->>'mimetype',new.metadata->>'contentType',''));
  if object_size is not null and (object_size<1 or object_size>52428800) then raise exception 'Media object exceeds the 50 MB limit' using errcode='22023'; end if;
  if object_mime<>'' and not (object_mime like 'image/%' or object_mime like 'video/%' or object_mime like 'audio/%'
    or object_mime in ('application/pdf','text/plain','application/zip','application/x-zip-compressed','application/octet-stream',
      'application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint','application/vnd.openxmlformats-officedocument.presentationml.presentation'))
  then raise exception 'Unsupported media MIME type' using errcode='22023'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_storage_upload() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_storage_upload on storage.objects;
create trigger enforce_rozygram_storage_upload before insert or update on storage.objects for each row execute function private.enforce_rozygram_storage_upload();
