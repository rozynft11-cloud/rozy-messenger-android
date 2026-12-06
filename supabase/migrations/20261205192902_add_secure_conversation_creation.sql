
create or replace function public.create_conversation(
  p_kind text,
  p_title text,
  p_member_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_member_ids uuid[];
  v_conversation_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if p_kind not in ('direct', 'group', 'channel') then
    raise exception 'Invalid conversation kind' using errcode = '22023';
  end if;

  select array_agg(distinct member_id)
    into v_member_ids
  from unnest(coalesce(p_member_ids, array[]::uuid[])) as input(member_id)
  where member_id is not null;

  if v_member_ids is null or cardinality(v_member_ids) = 0 then
    raise exception 'At least one member is required' using errcode = '22023';
  end if;

  if cardinality(v_member_ids) > 100 then
    raise exception 'A conversation can have at most 100 initial members' using errcode = '22023';
  end if;

  if not (v_user_id = any(v_member_ids)) then
    raise exception 'The creator must be included in the member list' using errcode = '22023';
  end if;

  if p_kind = 'direct' and cardinality(v_member_ids) <> 2 then
    raise exception 'A direct conversation must have exactly two members' using errcode = '22023';
  end if;

  if p_kind = 'group' and cardinality(v_member_ids) < 2 then
    raise exception 'A group must have at least two members' using errcode = '22023';
  end if;

  insert into public.conversations (kind, title, created_by)
  values (
    p_kind,
    nullif(btrim(coalesce(p_title, '')), ''),
    v_user_id
  )
  returning id into v_conversation_id;

  insert into public.conversation_members (conversation_id, user_id, role)
  select
    v_conversation_id,
    member_id,
    case when member_id = v_user_id then 'owner' else 'member' end
  from unnest(v_member_ids) as members(member_id);

  return v_conversation_id;
end;
$function$;

revoke all on function public.create_conversation(text, text, uuid[]) from public;
revoke all on function public.create_conversation(text, text, uuid[]) from anon;
revoke all on function public.create_conversation(text, text, uuid[]) from authenticated;
grant execute on function public.create_conversation(text, text, uuid[]) to authenticated;