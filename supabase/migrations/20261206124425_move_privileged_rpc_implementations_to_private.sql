alter function public.add_conversation_member(uuid,uuid) set schema private;
alter function public.consume_api_rate_limit(text,integer) set schema private;
alter function public.create_channel(text,text) set schema private;
alter function public.create_conversation(text,text,uuid[]) set schema private;
alter function public.create_conversation_invite(uuid,integer,timestamptz) set schema private;
alter function public.create_group_conversation(text,uuid[]) set schema private;
alter function public.edit_own_message(uuid,text) set schema private;
alter function public.join_conversation_invite(text) set schema private;
alter function public.remove_conversation_member(uuid,uuid) set schema private;
alter function public.revoke_conversation_invite(text) set schema private;
alter function public.set_conversation_member_role(uuid,uuid,text) set schema private;
alter function public.soft_delete_own_message(uuid) set schema private;
alter function public.update_conversation_settings(uuid,text,text,text,boolean) set schema private;

create function public.add_conversation_member(target_conversation_id uuid,new_member_id uuid) returns void language sql security invoker set search_path to '' as $function$ select private.add_conversation_member(target_conversation_id,new_member_id); $function$;
create function public.consume_api_rate_limit(route_key text,max_requests integer default 120) returns boolean language sql security invoker set search_path to '' as $function$ select private.consume_api_rate_limit(route_key,max_requests); $function$;
create function public.create_channel(channel_title text,channel_description text default ''::text) returns uuid language sql security invoker set search_path to '' as $function$ select private.create_channel(channel_title,channel_description); $function$;
create function public.create_conversation(p_kind text,p_title text,p_member_ids uuid[]) returns uuid language sql security invoker set search_path to '' as $function$ select private.create_conversation(p_kind,p_title,p_member_ids); $function$;
create function public.create_conversation_invite(target_conversation_id uuid,invite_max_uses integer default 100,invite_expires_at timestamptz default null) returns text language sql security invoker set search_path to '' as $function$ select private.create_conversation_invite(target_conversation_id,invite_max_uses,invite_expires_at); $function$;
create function public.create_group_conversation(group_title text,member_ids uuid[]) returns uuid language sql security invoker set search_path to '' as $function$ select private.create_group_conversation(group_title,member_ids); $function$;
create function public.edit_own_message(p_message_id uuid,p_body text) returns void language sql security invoker set search_path to '' as $function$ select private.edit_own_message(p_message_id,p_body); $function$;
create function public.join_conversation_invite(invite text) returns uuid language sql security invoker set search_path to '' as $function$ select private.join_conversation_invite(invite); $function$;
create function public.remove_conversation_member(target_conversation_id uuid,target_user_id uuid) returns void language sql security invoker set search_path to '' as $function$ select private.remove_conversation_member(target_conversation_id,target_user_id); $function$;
create function public.revoke_conversation_invite(invite text) returns void language sql security invoker set search_path to '' as $function$ select private.revoke_conversation_invite(invite); $function$;
create function public.set_conversation_member_role(target_conversation_id uuid,target_user_id uuid,new_role text) returns void language sql security invoker set search_path to '' as $function$ select private.set_conversation_member_role(target_conversation_id,target_user_id,new_role); $function$;
create function public.soft_delete_own_message(p_message_id uuid) returns void language sql security invoker set search_path to '' as $function$ select private.soft_delete_own_message(p_message_id); $function$;
create function public.update_conversation_settings(target_conversation_id uuid,new_title text default null,new_description text default null,new_public_username text default null,new_is_public boolean default null) returns void language sql security invoker set search_path to '' as $function$ select private.update_conversation_settings(target_conversation_id,new_title,new_description,new_public_username,new_is_public); $function$;

do $acl$
declare fn record;
begin
  for fn in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname in ('add_conversation_member','consume_api_rate_limit','create_channel','create_conversation','create_conversation_invite','create_group_conversation','edit_own_message','join_conversation_invite','remove_conversation_member','revoke_conversation_invite','set_conversation_member_role','soft_delete_own_message','update_conversation_settings')
  loop
    execute format('revoke all on function %s from public,anon',fn.signature);
    execute format('grant execute on function %s to authenticated',fn.signature);
  end loop;
end;
$acl$;

revoke all on function public.add_conversation_member(uuid,uuid) from public,anon;
revoke all on function public.consume_api_rate_limit(text,integer) from public,anon;
revoke all on function public.create_channel(text,text) from public,anon;
revoke all on function public.create_conversation(text,text,uuid[]) from public,anon;
revoke all on function public.create_conversation_invite(uuid,integer,timestamptz) from public,anon;
revoke all on function public.create_group_conversation(text,uuid[]) from public,anon;
revoke all on function public.edit_own_message(uuid,text) from public,anon;
revoke all on function public.join_conversation_invite(text) from public,anon;
revoke all on function public.remove_conversation_member(uuid,uuid) from public,anon;
revoke all on function public.revoke_conversation_invite(text) from public,anon;
revoke all on function public.set_conversation_member_role(uuid,uuid,text) from public,anon;
revoke all on function public.soft_delete_own_message(uuid) from public,anon;
revoke all on function public.update_conversation_settings(uuid,text,text,text,boolean) from public,anon;

grant execute on function public.add_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.consume_api_rate_limit(text,integer) to authenticated;
grant execute on function public.create_channel(text,text) to authenticated;
grant execute on function public.create_conversation(text,text,uuid[]) to authenticated;
grant execute on function public.create_conversation_invite(uuid,integer,timestamptz) to authenticated;
grant execute on function public.create_group_conversation(text,uuid[]) to authenticated;
grant execute on function public.edit_own_message(uuid,text) to authenticated;
grant execute on function public.join_conversation_invite(text) to authenticated;
grant execute on function public.remove_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.revoke_conversation_invite(text) to authenticated;
grant execute on function public.set_conversation_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.soft_delete_own_message(uuid) to authenticated;
grant execute on function public.update_conversation_settings(uuid,text,text,text,boolean) to authenticated;
