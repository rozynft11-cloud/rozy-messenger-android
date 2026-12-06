
create or replace function public.set_conversation_member_role(
  target_conversation_id uuid, target_user_id uuid, new_role text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if new_role not in ('admin','member') then raise exception 'Role must be admin or member'; end if;
  if not exists (
    select 1 from public.conversation_members
    where conversation_id=target_conversation_id and user_id=auth.uid() and role='owner'
  ) then raise exception 'Only the owner can change administrator roles' using errcode='42501'; end if;
  update public.conversation_members
  set role=new_role
  where conversation_id=target_conversation_id and user_id=target_user_id and role <> 'owner';
  if not found then raise exception 'Member not found or cannot change owner role'; end if;
end;
$$;
revoke all on function public.set_conversation_member_role(uuid,uuid,text) from public,anon;
grant execute on function public.set_conversation_member_role(uuid,uuid,text) to authenticated;