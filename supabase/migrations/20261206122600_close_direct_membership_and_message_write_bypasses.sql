-- Close direct-table insertion paths that could bypass the conversation member cap.
-- Conversation creation and membership changes now go only through validated RPCs.

create or replace function public.create_conversation(p_kind text,p_title text,p_member_ids uuid[])
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare v_user_id uuid:=auth.uid(); v_member_ids uuid[]; v_conversation_id uuid; v_member_count integer;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_kind is null or p_kind not in ('direct','group','channel') then raise exception 'Invalid conversation kind' using errcode='22023'; end if;
  if p_title is not null and char_length(btrim(p_title))>100 then raise exception 'Conversation title cannot exceed 100 characters' using errcode='22023'; end if;
  if exists(select 1 from unnest(coalesce(p_member_ids,array[]::uuid[])) x(member_id) where x.member_id is null) then raise exception 'Member IDs cannot contain null values' using errcode='22023'; end if;
  select array_agg(distinct x.member_id),count(distinct x.member_id) into v_member_ids,v_member_count from unnest(coalesce(p_member_ids,array[]::uuid[])) x(member_id);
  if v_member_ids is null or v_member_count<2 or v_member_count>200 then raise exception 'A conversation must contain between 2 and 200 members' using errcode='22023'; end if;
  if not(v_user_id=any(v_member_ids)) then raise exception 'The creator must be included in the member list' using errcode='22023'; end if;
  if p_kind='direct' and v_member_count<>2 then raise exception 'A direct conversation must have exactly two members' using errcode='22023'; end if;
  if exists(select 1 from unnest(v_member_ids) x(member_id) left join public.profiles p on p.id=x.member_id where p.id is null) then raise exception 'One or more members do not exist'; end if;
  if exists(select 1 from unnest(v_member_ids) x(member_id) join public.user_blocks b on (b.blocker_id=v_user_id and b.blocked_id=x.member_id) or (b.blocker_id=x.member_id and b.blocked_id=v_user_id) where x.member_id<>v_user_id) then raise exception 'A selected member is unavailable'; end if;
  if p_kind='direct' then
    perform pg_advisory_xact_lock(hashtextextended(
      least(v_user_id::text,(select x.member_id::text from unnest(v_member_ids) x(member_id) where x.member_id<>v_user_id limit 1))
      ||':'||
      greatest(v_user_id::text,(select x.member_id::text from unnest(v_member_ids) x(member_id) where x.member_id<>v_user_id limit 1)),0));
    select c.id into v_conversation_id from public.conversations c
      join public.conversation_members a on a.conversation_id=c.id and a.user_id=v_user_id
      join public.conversation_members b on b.conversation_id=c.id and b.user_id=(select x.member_id from unnest(v_member_ids) x(member_id) where x.member_id<>v_user_id limit 1)
      where c.kind='direct' limit 1;
    if v_conversation_id is not null then return v_conversation_id; end if;
  end if;
  insert into public.conversations(kind,title,created_by) values(p_kind,nullif(btrim(coalesce(p_title,'')),''),v_user_id) returning id into v_conversation_id;
  insert into public.conversation_members(conversation_id,user_id,role)
    select v_conversation_id,x.member_id,case when x.member_id=v_user_id then 'owner' else 'member' end from unnest(v_member_ids) x(member_id);
  return v_conversation_id;
end;
$function$;

create or replace function public.create_group_conversation(group_title text,member_ids uuid[])
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); new_conversation_id uuid; requested_count integer;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if group_title is null or char_length(btrim(group_title)) not between 1 and 80 then raise exception 'Group title must be between 1 and 80 characters' using errcode='22023'; end if;
  if coalesce(cardinality(member_ids),0)>200 then raise exception 'A group can contain at most 200 total members' using errcode='22023'; end if;
  if exists(select 1 from unnest(coalesce(member_ids,array[]::uuid[])) x(member_id) where x.member_id is null) then raise exception 'Member IDs cannot contain null values' using errcode='22023'; end if;
  select count(distinct x.member_id) into requested_count from unnest(coalesce(member_ids,array[]::uuid[])) x(member_id) where x.member_id<>current_user_id;
  if requested_count<1 then raise exception 'A group must contain at least one other member' using errcode='22023'; end if;
  if requested_count>199 then raise exception 'A group can contain at most 200 total members' using errcode='22023'; end if;
  if exists(select 1 from unnest(coalesce(member_ids,array[]::uuid[])) x(member_id) left join public.profiles p on p.id=x.member_id where p.id is null) then raise exception 'One or more members do not exist'; end if;
  if exists(select 1 from unnest(coalesce(member_ids,array[]::uuid[])) x(member_id) join public.user_blocks b on (b.blocker_id=current_user_id and b.blocked_id=x.member_id) or (b.blocker_id=x.member_id and b.blocked_id=current_user_id) where x.member_id<>current_user_id) then raise exception 'A selected member is unavailable'; end if;
  insert into public.conversations(kind,title,created_by) values('group',btrim(group_title),current_user_id) returning id into new_conversation_id;
  insert into public.conversation_members(conversation_id,user_id,role) values(new_conversation_id,current_user_id,'owner');
  insert into public.conversation_members(conversation_id,user_id,role)
    select new_conversation_id,x.member_id,'member' from (select distinct member_id from unnest(member_ids) x(member_id) where member_id<>current_user_id) x;
  return new_conversation_id;
end;
$function$;

create or replace function public.create_direct_conversation(peer_id uuid)
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); new_conversation_id uuid; pair_lock bigint;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if peer_id is null or peer_id=current_user_id then raise exception 'Choose another user' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles p where p.id=peer_id) then raise exception 'User not found'; end if;
  if exists(select 1 from public.user_blocks b where (b.blocker_id=current_user_id and b.blocked_id=peer_id) or (b.blocker_id=peer_id and b.blocked_id=current_user_id)) then raise exception 'Conversation unavailable'; end if;
  pair_lock:=hashtextextended(least(current_user_id::text,peer_id::text)||':'||greatest(current_user_id::text,peer_id::text),0);
  perform pg_advisory_xact_lock(pair_lock);
  select c.id into new_conversation_id from public.conversations c
    join public.conversation_members mine on mine.conversation_id=c.id and mine.user_id=current_user_id
    join public.conversation_members peer on peer.conversation_id=c.id and peer.user_id=peer_id where c.kind='direct' limit 1;
  if new_conversation_id is not null then return new_conversation_id; end if;
  insert into public.conversations(kind,created_by) values('direct',current_user_id) returning id into new_conversation_id;
  insert into public.conversation_members(conversation_id,user_id,role) values(new_conversation_id,current_user_id,'owner'),(new_conversation_id,peer_id,'member');
  return new_conversation_id;
end;
$function$;

create or replace function public.edit_own_message(p_message_id uuid,p_body text)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_message_id is null or p_body is null or char_length(btrim(p_body))<1 or char_length(p_body)>20000 then raise exception 'Message text must contain 1 to 20000 characters' using errcode='22023'; end if;
  update public.messages set body=p_body,edited_at=now()
    where id=p_message_id and sender_id=current_user_id and deleted_at is null and private.is_conversation_member(conversation_id);
  if not found then raise exception 'Message not found or not editable' using errcode='42501'; end if;
end;
$function$;

create or replace function public.soft_delete_own_message(p_message_id uuid)
returns void language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid();
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_message_id is null then raise exception 'Message ID is required' using errcode='22023'; end if;
  update public.messages set body='',deleted_at=now()
    where id=p_message_id and sender_id=current_user_id and deleted_at is null and private.is_conversation_member(conversation_id);
  if not found then raise exception 'Message not found or not deletable' using errcode='42501'; end if;
end;
$function$;

drop policy if exists "Conversation creators can add initial members" on public.conversation_members;
revoke insert on public.conversation_members from anon,authenticated;
drop policy if exists "Signed-in users can create conversations" on public.conversations;
revoke insert on public.conversations from anon,authenticated;
drop policy if exists "Members can edit their own messages" on public.messages;
revoke update on public.messages from anon,authenticated;
revoke update on public.profiles from authenticated;
grant update(username,display_name,avatar_url,bio) on public.profiles to authenticated;

drop policy if exists "Users can update own reactions" on public.message_reactions;
create policy "Users can update own reactions" on public.message_reactions for update to authenticated
using(user_id=(select auth.uid()))
with check(user_id=(select auth.uid()) and exists(
  select 1 from public.messages m where m.id=message_reactions.message_id and m.deleted_at is null and private.is_conversation_member(m.conversation_id)
));

drop policy if exists "Members and public channel visitors can view pins" on public.pinned_messages;
create policy "Members and public channel visitors can view pins" on public.pinned_messages for select to authenticated
using(exists(
  select 1 from public.messages m where m.id=pinned_messages.message_id and m.conversation_id=pinned_messages.conversation_id and m.deleted_at is null
  and (private.is_conversation_member(pinned_messages.conversation_id) or exists(
    select 1 from public.conversations c join public.conversation_settings s on s.conversation_id=c.id
    where c.id=pinned_messages.conversation_id and c.kind='channel' and s.is_public=true
  ))
));
