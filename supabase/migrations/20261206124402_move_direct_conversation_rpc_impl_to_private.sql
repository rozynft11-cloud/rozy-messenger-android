alter function public.create_direct_conversation(uuid) set schema private;
create function public.create_direct_conversation(peer_id uuid)
returns uuid language sql security invoker set search_path to ''
as $function$ select private.create_direct_conversation(peer_id); $function$;
revoke all on function private.create_direct_conversation(uuid) from public,anon;
grant execute on function private.create_direct_conversation(uuid) to authenticated;
revoke all on function public.create_direct_conversation(uuid) from public,anon;
grant execute on function public.create_direct_conversation(uuid) to authenticated;
