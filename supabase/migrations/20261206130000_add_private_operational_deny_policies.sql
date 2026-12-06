-- Explicitly deny direct application-role access to private operational data.
-- SECURITY DEFINER functions and service_role operations continue to work.
CREATE POLICY deny_client_access_api_rate_limits
  ON private.api_rate_limits FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

CREATE POLICY deny_client_access_conversation_invites
  ON private.conversation_invites FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

CREATE POLICY deny_client_access_notification_outbox
  ON private.notification_outbox FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

CREATE POLICY deny_client_access_notification_worker_secrets
  ON private.notification_worker_secrets FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

CREATE INDEX IF NOT EXISTS conversation_invites_created_by_idx
  ON private.conversation_invites (created_by);
