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
    if new.platform not in ('android','ios','web') then raise exception 'Unsupported device platform' using errcode='22023'; end if;
  end if;
  return new;
end;
$function$;
revoke all on function private.set_rozygram_server_managed_fields() from public,anon,authenticated;
drop trigger if exists messages_set_server_managed_fields on public.messages;
create trigger messages_set_server_managed_fields before insert on public.messages for each row execute function private.set_rozygram_server_managed_fields();
drop trigger if exists attachments_set_server_managed_fields on public.message_attachments;
create trigger attachments_set_server_managed_fields before insert on public.message_attachments for each row execute function private.set_rozygram_server_managed_fields();
drop trigger if exists reactions_set_server_managed_fields on public.message_reactions;
create trigger reactions_set_server_managed_fields before insert on public.message_reactions for each row execute function private.set_rozygram_server_managed_fields();
drop trigger if exists profiles_set_server_managed_fields on public.profiles;
create trigger profiles_set_server_managed_fields before insert on public.profiles for each row execute function private.set_rozygram_server_managed_fields();
drop trigger if exists devices_set_server_managed_fields on public.device_tokens;
create trigger devices_set_server_managed_fields before insert on public.device_tokens for each row execute function private.set_rozygram_server_managed_fields();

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
  if new.message_type not in ('text','image','video','audio','file','system') then raise exception 'Unsupported message type' using errcode='22023'; end if;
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

create or replace function private.validate_rozygram_reaction()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare target_conversation_id uuid; target_deleted_at timestamptz;
begin
  if auth.uid() is not null and new.user_id is distinct from auth.uid() then raise exception 'Reaction owner must match authenticated user' using errcode='42501'; end if;
  if length(new.emoji)<1 or length(new.emoji)>32 then raise exception 'Reaction must contain 1 to 32 characters' using errcode='22023'; end if;
  select conversation_id,deleted_at into target_conversation_id,target_deleted_at from public.messages where id=new.message_id;
  if not found or target_deleted_at is not null or not private.is_conversation_member(target_conversation_id) then raise exception 'Reaction target must be an active message in a conversation you belong to' using errcode='42501'; end if;
  return new;
end;
$function$;
revoke all on function private.validate_rozygram_reaction() from public,anon,authenticated;
drop trigger if exists validate_rozygram_reaction_before_write on public.message_reactions;
create trigger validate_rozygram_reaction_before_write before insert or update on public.message_reactions for each row execute function private.validate_rozygram_reaction();
