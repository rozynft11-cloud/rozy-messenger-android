create or replace function private.consume_internal_rate_limit(p_route_key text,p_max_requests integer)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); current_count integer;
begin
  if auth.role() is not distinct from 'service_role' then return true; end if;
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_route_key not in ('internal:conversation_create','internal:invite_create','internal:membership_add','internal:message_send','internal:media_attach','internal:reaction_write')
     or p_max_requests is null or p_max_requests<1 or p_max_requests>120 then raise exception 'Invalid internal rate limit configuration' using errcode='22023'; end if;
  insert into private.api_rate_limits(user_id,route_key,window_start,request_count)
  values(current_user_id,p_route_key,date_trunc('minute',now()),1)
  on conflict(user_id,route_key,window_start) do update set request_count=private.api_rate_limits.request_count+1
  returning request_count into current_count;
  return current_count<=p_max_requests;
end;
$function$;
revoke all on function private.consume_internal_rate_limit(text,integer) from public,anon,authenticated;

create or replace function private.enforce_rozygram_conversation_create_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if not private.consume_internal_rate_limit('internal:conversation_create',20) then raise exception 'Conversation creation rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_conversation_create_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_conversation_create_rate_limit on public.conversations;
create trigger enforce_rozygram_conversation_create_rate_limit before insert on public.conversations for each row execute function private.enforce_rozygram_conversation_create_rate_limit();

create or replace function private.enforce_rozygram_invite_create_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if not private.consume_internal_rate_limit('internal:invite_create',20) then raise exception 'Invite creation rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_invite_create_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_invite_create_rate_limit on private.conversation_invites;
create trigger enforce_rozygram_invite_create_rate_limit before insert on private.conversation_invites for each row execute function private.enforce_rozygram_invite_create_rate_limit();

create or replace function private.enforce_rozygram_membership_add_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare conversation_created_at timestamptz;
begin
  select c.created_at into conversation_created_at from public.conversations c where c.id=new.conversation_id;
  if conversation_created_at is null then raise exception 'Conversation not found'; end if;
  if conversation_created_at<now()-interval '1 minute' and not private.consume_internal_rate_limit('internal:membership_add',30) then raise exception 'Membership addition rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_membership_add_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_membership_add_rate_limit on public.conversation_members;
create trigger enforce_rozygram_membership_add_rate_limit before insert on public.conversation_members for each row execute function private.enforce_rozygram_membership_add_rate_limit();

create or replace function private.validate_rozygram_message_insert()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); reply_conversation_id uuid; reply_deleted_at timestamptz; path_parts text[]; actual_size bigint; actual_mime text;
begin
  if auth.role() is distinct from 'service_role' then
    if current_user_id is null or new.sender_id is distinct from current_user_id then raise exception 'Sender must match the authenticated user' using errcode='42501'; end if;
    if not private.is_conversation_member(new.conversation_id) then raise exception 'Conversation membership required' using errcode='42501'; end if;
    if not private.consume_internal_rate_limit('internal:message_send',120) then raise exception 'Message send rate limit exceeded' using errcode='P0001'; end if;
  end if;
  if char_length(new.body)>20000 then raise exception 'Message body exceeds 20000 characters' using errcode='22023'; end if;
  if new.reply_to is not null then
    select m.conversation_id,m.deleted_at into reply_conversation_id,reply_deleted_at from public.messages m where m.id=new.reply_to;
    if not found or reply_conversation_id is distinct from new.conversation_id or reply_deleted_at is not null then raise exception 'Reply target must be an active message in the same conversation' using errcode='22023'; end if;
  end if;
  if new.media_path is null then return new; end if;
  if new.message_type not in ('image','video','audio','file') then raise exception 'Only media messages can include a storage path' using errcode='22023'; end if;
  path_parts:=storage.foldername(new.media_path);
  if coalesce(array_length(path_parts,1),0)<>2 or path_parts[1]<>new.conversation_id::text or path_parts[2]<>new.sender_id::text then raise exception 'Media path must belong to this conversation and sender' using errcode='42501'; end if;
  select coalesce(nullif(o.metadata->>'size',''),nullif(o.metadata->>'contentLength',''))::bigint,lower(coalesce(o.metadata->>'mimetype',o.metadata->>'contentType',''))
    into actual_size,actual_mime from storage.objects o where o.bucket_id='rozygram-media' and o.name=new.media_path and o.is_delete_marker is not true limit 1;
  if actual_size is null or actual_size<1 or actual_size>52428800 then raise exception 'Media object is missing or exceeds the 50 MB limit' using errcode='22023'; end if;
  if actual_mime='' then raise exception 'Media object MIME metadata is missing' using errcode='22023'; end if;
  if new.message_type='image' and actual_mime not like 'image/%' then raise exception 'Image message requires an image file' using errcode='22023'; end if;
  if new.message_type='video' and actual_mime not like 'video/%' then raise exception 'Video message requires a video file' using errcode='22023'; end if;
  if new.message_type='audio' and actual_mime not like 'audio/%' then raise exception 'Audio message requires an audio file' using errcode='22023'; end if;
  return new;
end;
$function$;

create or replace function private.validate_rozygram_attachment_insert()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); message_conversation_id uuid; message_sender_id uuid; message_deleted_at timestamptz; actual_size bigint; actual_mime text; attachment_count integer; path_parts text[];
begin
  if current_user_id is null or new.uploaded_by is distinct from current_user_id then raise exception 'Authentication required or uploader mismatch' using errcode='42501'; end if;
  if not private.consume_internal_rate_limit('internal:media_attach',30) then raise exception 'Media attachment rate limit exceeded' using errcode='P0001'; end if;
  if new.message_id is null or new.storage_path is null or new.file_name is null or btrim(new.file_name)='' or char_length(new.file_name)>255
     or new.mime_type is null or char_length(new.mime_type)>120 or new.size_bytes is null or new.size_bytes<1 or new.size_bytes>52428800 then raise exception 'Invalid attachment metadata' using errcode='22023'; end if;
  if position('/' in new.file_name)>0 or position(chr(92) in new.file_name)>0 then raise exception 'Invalid attachment file name' using errcode='22023'; end if;
  if (new.width is not null and (new.width<1 or new.width>20000)) or (new.height is not null and (new.height<1 or new.height>20000)) or (new.duration_ms is not null and (new.duration_ms<0 or new.duration_ms>86400000)) then raise exception 'Invalid attachment dimensions or duration' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(new.message_id::text,0));
  select m.conversation_id,m.sender_id,m.deleted_at into message_conversation_id,message_sender_id,message_deleted_at from public.messages m where m.id=new.message_id;
  if not found or message_sender_id is distinct from current_user_id or message_deleted_at is not null or not private.is_conversation_member(message_conversation_id) then raise exception 'Message not found, not owned, deleted or inaccessible' using errcode='42501'; end if;
  path_parts:=storage.foldername(new.storage_path);
  if coalesce(array_length(path_parts,1),0)<>2 or path_parts[1]<>message_conversation_id::text or path_parts[2]<>current_user_id::text then raise exception 'Attachment storage path does not match conversation and uploader' using errcode='42501'; end if;
  select coalesce(nullif(o.metadata->>'size',''),nullif(o.metadata->>'contentLength',''))::bigint,lower(coalesce(o.metadata->>'mimetype',o.metadata->>'contentType',''))
    into actual_size,actual_mime from storage.objects o where o.bucket_id='rozygram-media' and o.name=new.storage_path and o.is_delete_marker is not true limit 1;
  if actual_size is null or actual_size<>new.size_bytes then raise exception 'Stored object size does not match attachment metadata' using errcode='22023'; end if;
  if actual_mime='' or actual_mime<>lower(new.mime_type) then raise exception 'Stored object MIME type does not match attachment metadata' using errcode='22023'; end if;
  select count(*) into attachment_count from public.message_attachments a where a.message_id=new.message_id;
  if attachment_count>=100 then raise exception 'A message can have at most 100 attachments' using errcode='22023'; end if;
  return new;
end;
$function$;

create or replace function private.enforce_rozygram_reaction_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if not private.consume_internal_rate_limit('internal:reaction_write',60) then raise exception 'Reaction rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_reaction_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_reaction_rate_limit on public.message_reactions;
create trigger enforce_rozygram_reaction_rate_limit before insert or update on public.message_reactions for each row execute function private.enforce_rozygram_reaction_rate_limit();
