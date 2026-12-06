create index if not exists conversations_created_by_idx on public.conversations (created_by);
create index if not exists messages_reply_to_idx on public.messages (reply_to);
