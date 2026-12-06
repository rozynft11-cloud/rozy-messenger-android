-- Keep per-user API cleanup efficient and make the pending notification
-- outbox index stable for future batch dispatch workers.

create index if not exists api_rate_limits_user_window_idx
  on private.api_rate_limits (user_id, window_start);

create index if not exists notification_outbox_pending_cursor_idx
  on private.notification_outbox (created_at, id)
  where processed_at is null;

create index if not exists conversation_invites_expiry_idx
  on private.conversation_invites (expires_at)
  where revoked_at is null and expires_at is not null;
