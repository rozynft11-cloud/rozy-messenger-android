alter table public.messages
  add constraint messages_body_length_check check(char_length(body)<=20000),
  add constraint messages_media_path_length_check check(media_path is null or char_length(media_path)<=512),
  add constraint messages_media_type_path_check check(
    (message_type in ('image','video','audio','file') and media_path is not null)
    or (message_type in ('text','system') and media_path is null)
  );

create or replace function private.validate_rozygram_message_insert()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare
  current_user_id uuid:=auth.uid();
  reply_conversation_id uuid;
  reply_deleted_at timestamptz;
  path_parts text[];
  actual_size bigint;
  actual_mime text;
begin
  if auth.role() is distinct from 'service_role' then
    if current_user_id is null or new.sender_id is distinct from current_user_id then raise exception 'Sender must match the authenticated user' using errcode='42501'; end if;
    if not private.is_conversation_member(new.conversation_id) then raise exception 'Conversation membership required' using errcode='42501'; end if;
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
revoke all on function private.validate_rozygram_message_insert() from public,anon,authenticated;
drop trigger if exists validate_rozygram_message_before_insert on public.messages;
create trigger validate_rozygram_message_before_insert before insert on public.messages
for each row execute function private.validate_rozygram_message_insert();
