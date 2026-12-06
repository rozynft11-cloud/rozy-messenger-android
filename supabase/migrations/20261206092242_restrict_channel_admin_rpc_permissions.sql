
revoke all on function public.create_channel(text,text) from public, anon;
revoke all on function public.add_conversation_member(uuid,uuid) from public, anon;
revoke all on function public.remove_conversation_member(uuid,uuid) from public, anon;
revoke all on function public.update_conversation_settings(uuid,text,text,text,boolean) from public, anon;
grant execute on function public.create_channel(text,text) to authenticated;
grant execute on function public.add_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.remove_conversation_member(uuid,uuid) to authenticated;
grant execute on function public.update_conversation_settings(uuid,text,text,text,boolean) to authenticated;