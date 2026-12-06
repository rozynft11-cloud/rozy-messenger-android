create or replace function public.create_group_conversation(group_title text, member_ids uuid[])
returns uuid
language plpgsql
set search_path to ''
as $function$
declare
  current_user_id uuid := auth.uid();
  new_conversation_id uuid;
  requested_count integer;
begin
  if current_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if group_title is null or length(btrim(group_title)) < 1 or length(group_title) > 80 then
    raise exception 'Group title must be between 1 and 80 characters';
  end if;
  if coalesce(cardinality(member_ids), 0) > 200 then
    raise exception 'A group can contain at most 200 total members';
  end if;

  select count(distinct requested.member_id) into requested_count
  from unnest(coalesce(member_ids, array[]::uuid[])) as requested(member_id)
  where requested.member_id <> current_user_id;

  if requested_count > 199 then
    raise exception 'A group can contain at most 200 total members';
  end if;

  if exists (
    select 1
    from unnest(coalesce(member_ids, array[]::uuid[])) as requested(member_id)
    left join public.profiles p on p.id = requested.member_id
    where p.id is null
  ) then
    raise exception 'One or more members do not exist';
  end if;

  if exists (
    select 1
    from unnest(coalesce(member_ids, array[]::uuid[])) as requested(member_id)
    join public.user_blocks b
      on (b.blocker_id = current_user_id and b.blocked_id = requested.member_id)
      or (b.blocker_id = requested.member_id and b.blocked_id = current_user_id)
  ) then
    raise exception 'A selected member is unavailable';
  end if;

  insert into public.conversations (kind, title, created_by)
  values ('group', btrim(group_title), current_user_id)
  returning id into new_conversation_id;

  insert into public.conversation_members (conversation_id, user_id, role)
  values (new_conversation_id, current_user_id, 'owner');

  insert into public.conversation_members (conversation_id, user_id, role)
  select new_conversation_id, requested.member_id, 'member'
  from (
    select distinct requested.member_id
    from unnest(coalesce(member_ids, array[]::uuid[])) as requested(member_id)
    where requested.member_id <> current_user_id
  ) requested;

  return new_conversation_id;
end;
$function$;