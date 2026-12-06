-- Preserve the authenticated RPC surface while serializing administrative changes
-- on the conversation row and validating all nullable inputs explicitly.

create or replace function public.add_conversation_member(target_conversation_id uuid, new_member_id uuid)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid := auth.uid(); conversation_kind text; member_count integer;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if target_conversation_id is null or new_member_id is null then raise exception 'Conversation and member are required' using errcode = '22023'; end if;
  select c.kind into conversation_kind from public.conversations c where c.id = target_conversation_id for update;
  if conversation_kind is null or conversation_kind not in ('group','channel') then raise exception 'Members can only be added to groups or channels'; end if;
  if not exists (select 1 from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id and cm.role in ('owner','admin')) then raise exception 'Only conversation admins can add members' using errcode='42501'; end if;
  if not exists (select 1 from public.profiles p where p.id=new_member_id) then raise exception 'User not found'; end if;
  if exists (select 1 from public.user_blocks b where (b.blocker_id=current_user_id and b.blocked_id=new_member_id) or (b.blocker_id=new_member_id and b.blocked_id=current_user_id)) then raise exception 'This user is unavailable'; end if;
  if exists (select 1 from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=new_member_id) then return; end if;
  select count(*) into member_count from public.conversation_members cm where cm.conversation_id=target_conversation_id;
  if member_count >= 200 then raise exception 'Conversation member limit reached (200)'; end if;
  insert into public.conversation_members(conversation_id,user_id,role) values(target_conversation_id,new_member_id,'member') on conflict do nothing;
end;
$function$;

create or replace function public.create_conversation_invite(target_conversation_id uuid, invite_max_uses integer default 100, invite_expires_at timestamptz default null)
returns text language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid := auth.uid(); target_kind text; invite text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if target_conversation_id is null then raise exception 'Conversation is required' using errcode='22023'; end if;
  if invite_max_uses is null or invite_max_uses < 1 or invite_max_uses > 10000 then raise exception 'Invite use limit must be between 1 and 10000' using errcode='22023'; end if;
  if invite_expires_at is not null and (invite_expires_at <= now() or invite_expires_at > now()+interval '1 year') then raise exception 'Invite expiry must be within the next year' using errcode='22023'; end if;
  select c.kind into target_kind from public.conversations c where c.id=target_conversation_id for update;
  if target_kind is null or target_kind not in ('group','channel') then raise exception 'Only groups and channels support invites'; end if;
  if not exists (select 1 from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id and cm.role in ('owner','admin')) then raise exception 'Only group/channel admins can create invites' using errcode='42501'; end if;
  insert into private.conversation_invites(conversation_id,created_by,max_uses,expires_at) values(target_conversation_id,current_user_id,invite_max_uses,invite_expires_at) returning invite_code into invite;
  return invite;
end;
$function$;

create or replace function public.remove_conversation_member(target_conversation_id uuid, target_user_id uuid)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid := auth.uid(); actor_role text; target_role text; target_kind text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if target_conversation_id is null or target_user_id is null then raise exception 'Conversation and user are required' using errcode='22023'; end if;
  select c.kind into target_kind from public.conversations c where c.id=target_conversation_id for update;
  if target_kind is null or target_kind not in ('group','channel') then raise exception 'Members can only be removed from groups or channels'; end if;
  select cm.role into actor_role from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id;
  if actor_role is null then raise exception 'You are not a member of this conversation' using errcode='42501'; end if;
  if target_user_id <> current_user_id and actor_role not in ('owner','admin') then raise exception 'Only admins can remove other members' using errcode='42501'; end if;
  select cm.role into target_role from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=target_user_id;
  if target_role is null then raise exception 'Member not found'; end if;
  if target_user_id <> current_user_id and target_role='owner' then raise exception 'The owner cannot be removed'; end if;
  if target_user_id=current_user_id and actor_role='owner' then raise exception 'Transfer ownership before leaving this conversation'; end if;
  delete from public.conversation_members where conversation_id=target_conversation_id and user_id=target_user_id;
end;
$function$;

create or replace function public.set_conversation_member_role(target_conversation_id uuid,target_user_id uuid,new_role text)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid := auth.uid(); target_kind text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if target_conversation_id is null or target_user_id is null or new_role is null or new_role not in ('admin','member') then raise exception 'Conversation, user and a valid role (admin/member) are required' using errcode='22023'; end if;
  select c.kind into target_kind from public.conversations c where c.id=target_conversation_id for update;
  if target_kind is null or target_kind not in ('group','channel') then raise exception 'Only groups and channels have member roles'; end if;
  if not exists (select 1 from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id and cm.role='owner') then raise exception 'Only the owner can change administrator roles' using errcode='42501'; end if;
  update public.conversation_members set role=new_role where conversation_id=target_conversation_id and user_id=target_user_id and role <> 'owner';
  if not found then raise exception 'Member not found or cannot change owner role'; end if;
end;
$function$;

create or replace function public.update_conversation_settings(target_conversation_id uuid,new_title text default null,new_description text default null,new_public_username text default null,new_is_public boolean default null)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid := auth.uid(); target_kind text; clean_username text;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if target_conversation_id is null then raise exception 'Conversation is required' using errcode='22023'; end if;
  if new_title is not null and char_length(btrim(new_title)) not between 1 and 100 then raise exception 'Title must be between 1 and 100 characters' using errcode='22023'; end if;
  if new_description is not null and char_length(new_description)>1024 then raise exception 'Description cannot exceed 1024 characters' using errcode='22023'; end if;
  clean_username := case when new_public_username is null then null when btrim(new_public_username)='' then '' else btrim(new_public_username) end;
  if clean_username is not null and clean_username<>'' and clean_username !~ '^[A-Za-z0-9_]{5,32}$' then raise exception 'Public username must be 5-32 letters, numbers or underscores' using errcode='22023'; end if;
  select c.kind into target_kind from public.conversations c where c.id=target_conversation_id for update;
  if target_kind is null or target_kind not in ('group','channel') then raise exception 'Only groups and channels have these settings'; end if;
  if not exists (select 1 from public.conversation_members cm where cm.conversation_id=target_conversation_id and cm.user_id=current_user_id and cm.role in ('owner','admin')) then raise exception 'Only admins can update conversation settings' using errcode='42501'; end if;
  if new_title is not null then update public.conversations set title=btrim(new_title) where id=target_conversation_id; end if;
  insert into public.conversation_settings(conversation_id,description,public_username,is_public)
  values(target_conversation_id,coalesce(new_description,''),case when clean_username='' then null else clean_username end,coalesce(new_is_public,false))
  on conflict(conversation_id) do update set
    description=coalesce(new_description,public.conversation_settings.description),
    public_username=case when new_public_username is null then public.conversation_settings.public_username when clean_username='' then null else clean_username end,
    is_public=coalesce(new_is_public,public.conversation_settings.is_public),updated_at=now();
end;
$function$;

revoke all on function public.add_conversation_member(uuid,uuid) from public,anon;
grant execute on function public.add_conversation_member(uuid,uuid) to authenticated;
revoke all on function public.create_conversation_invite(uuid,integer,timestamptz) from public,anon;
grant execute on function public.create_conversation_invite(uuid,integer,timestamptz) to authenticated;
revoke all on function public.remove_conversation_member(uuid,uuid) from public,anon;
grant execute on function public.remove_conversation_member(uuid,uuid) to authenticated;
revoke all on function public.set_conversation_member_role(uuid,uuid,text) from public,anon;
grant execute on function public.set_conversation_member_role(uuid,uuid,text) to authenticated;
revoke all on function public.update_conversation_settings(uuid,text,text,text,boolean) from public,anon;
grant execute on function public.update_conversation_settings(uuid,text,text,text,boolean) to authenticated;
