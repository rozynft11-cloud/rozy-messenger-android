alter table public.messages
  drop constraint if exists messages_message_type_check;

alter table public.messages
  add constraint messages_message_type_check
  check (message_type = any (array['text','image','video','audio','file','system']::text[]));

create or replace function public.get_my_conversations()
returns table (
  conversation_id uuid,
  kind text,
  title text,
  peer_user_id uuid,
  peer_username text,
  peer_display_name text,
  last_message_body text,
  last_message_at timestamptz,
  unread_count bigint
)
language sql
stable
security invoker
set search_path = public, private, pg_temp
as $$
  select
    c.id as conversation_id,
    c.kind,
    c.title,
    case when c.kind = 'direct' then peer.user_id else null end as peer_user_id,
    case when c.kind = 'direct' then peer.username else null end as peer_username,
    case when c.kind = 'direct' then peer.display_name else null end as peer_display_name,
    last_message.body as last_message_body,
    last_message.created_at as last_message_at,
    coalesce(unread.total, 0)::bigint as unread_count
  from public.conversation_members mine
  join public.conversations c on c.id = mine.conversation_id
  left join lateral (
    select cm.user_id, p.username, p.display_name
    from public.conversation_members cm
    left join public.profiles p on p.id = cm.user_id
    where cm.conversation_id = c.id
      and cm.user_id <> auth.uid()
    order by cm.joined_at asc
    limit 1
  ) peer on true
  left join lateral (
    select m.body, m.created_at
    from public.messages m
    where m.conversation_id = c.id
      and m.deleted_at is null
    order by m.created_at desc
    limit 1
  ) last_message on true
  left join lateral (
    select count(*) as total
    from public.messages m
    where m.conversation_id = c.id
      and m.sender_id <> auth.uid()
      and m.deleted_at is null
      and m.created_at > coalesce(mine.last_read_at, '-infinity'::timestamptz)
  ) unread on true
  where mine.user_id = auth.uid()
  order by coalesce(last_message.created_at, c.updated_at) desc;
$$;

grant execute on function public.get_my_conversations() to authenticated;
