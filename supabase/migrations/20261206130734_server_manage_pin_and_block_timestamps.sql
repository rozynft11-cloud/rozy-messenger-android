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
  elsif tg_table_name='pinned_messages' or tg_table_name='user_blocks' then new.created_at:=now();
  end if;
  return new;
end;
$function$;
revoke all on function private.set_rozygram_server_managed_fields() from public,anon,authenticated;
drop trigger if exists pins_set_server_managed_fields on public.pinned_messages;
create trigger pins_set_server_managed_fields before insert on public.pinned_messages for each row execute function private.set_rozygram_server_managed_fields();
drop trigger if exists blocks_set_server_managed_fields on public.user_blocks;
create trigger blocks_set_server_managed_fields before insert on public.user_blocks for each row execute function private.set_rozygram_server_managed_fields();
