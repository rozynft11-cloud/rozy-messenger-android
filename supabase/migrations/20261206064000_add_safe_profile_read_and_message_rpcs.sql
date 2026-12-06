create or replace function public.update_my_profile(new_username text default null,
                                                           new_display_name text default null,
                                                           new_bio text default null)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required'; end if;
  update public.profiles
     set username = case when new_username is null then username else nullif(btrim(new_username), '') end,
         display_name = case when new_display_name is null then display_name else btrim(new_display_name) end,
         bio = case when new_bio is null then bio else btrim(new_bio) end
   where id = current_user_id;
  if not found then raise exception 'Profile not found'; end if;
end;
$$;

create or replace function public.mark_conversation_read(p_conversation_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  update public.conversation_members
     set last_read_at = now()
   where conversation_id = p_conversation_id and user_id = auth.uid();
  if not found then raise exception 'Conversation membership not found'; end if;
end;
$$;

create or replace function public.edit_own_message(p_message_id uuid, p_body text)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_body is null or length(p_body) > 20000 then raise exception 'Invalid message text'; end if;
  update public.messages
     set body = p_body, edited_at = now()
   where id = p_message_id and sender_id = auth.uid() and deleted_at is null;
  if not found then raise exception 'Message not found or not editable'; end if;
end;
$$;

create or replace function public.soft_delete_own_message(p_message_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  update public.messages
     set body = '', deleted_at = now()
   where id = p_message_id and sender_id = auth.uid() and deleted_at is null;
  if not found then raise exception 'Message not found or not deletable'; end if;
end;
$$;

revoke all on function public.update_my_profile(text,text,text) from public;
revoke all on function public.mark_conversation_read(uuid) from public;
revoke all on function public.edit_own_message(uuid,text) from public;
revoke all on function public.soft_delete_own_message(uuid) from public;
grant execute on function public.update_my_profile(text,text,text) to authenticated;
grant execute on function public.mark_conversation_read(uuid) to authenticated;
grant execute on function public.edit_own_message(uuid,text) to authenticated;
grant execute on function public.soft_delete_own_message(uuid) to authenticated;
