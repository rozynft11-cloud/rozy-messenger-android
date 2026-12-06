
create index if not exists message_attachments_uploaded_by_idx on public.message_attachments(uploaded_by);
create index if not exists pinned_messages_message_idx on public.pinned_messages(message_id);
create index if not exists pinned_messages_pinned_by_idx on public.pinned_messages(pinned_by);