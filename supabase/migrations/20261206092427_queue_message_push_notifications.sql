
create table if not exists private.notification_outbox (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  attempts integer not null default 0,
  last_error text,
  unique(message_id,recipient_id)
);
create index if not exists notification_outbox_pending_idx
  on private.notification_outbox(created_at) where processed_at is null;
revoke all on private.notification_outbox from public, anon, authenticated;
grant select,insert,update,delete on private.notification_outbox to service_role;

create or replace function private.enqueue_message_notifications()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.notification_outbox(message_id,recipient_id)
  select new.id, cm.user_id
  from public.conversation_members cm
  where cm.conversation_id = new.conversation_id
    and cm.user_id <> new.sender_id
    and not exists (
      select 1 from public.user_blocks b
      where (b.blocker_id = new.sender_id and b.blocked_id = cm.user_id)
         or (b.blocker_id = cm.user_id and b.blocked_id = new.sender_id)
    )
  on conflict (message_id,recipient_id) do nothing;
  return new;
end;
$$;
drop trigger if exists messages_enqueue_notifications on public.messages;
create trigger messages_enqueue_notifications
after insert on public.messages
for each row execute function private.enqueue_message_notifications();