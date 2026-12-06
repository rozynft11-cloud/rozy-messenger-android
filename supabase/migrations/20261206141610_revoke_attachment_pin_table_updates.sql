-- Attachment metadata and pin rows are immutable after creation.
-- Upload/attach and pin/unpin operations use narrowly scoped API/RPC paths;
-- authenticated clients must not update these rows directly.
revoke update on table public.message_attachments, public.pinned_messages
  from anon, authenticated;
