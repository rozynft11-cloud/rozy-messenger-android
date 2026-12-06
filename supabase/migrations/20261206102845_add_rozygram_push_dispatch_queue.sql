-- Enable defense-in-depth RLS on the private operational tables.
-- Their application access is through SECURITY DEFINER functions, and service_role
-- bypasses RLS for the Edge Function worker. No direct client policies are needed.
ALTER TABLE private.notification_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.api_rate_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.conversation_invites ENABLE ROW LEVEL SECURITY;

ALTER TABLE private.notification_outbox
  ADD COLUMN IF NOT EXISTS locked_at timestamptz,
  ADD COLUMN IF NOT EXISTS locked_by uuid,
  ADD COLUMN IF NOT EXISTS next_attempt_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS failed_at timestamptz;

CREATE INDEX IF NOT EXISTS notification_outbox_dispatch_idx
  ON private.notification_outbox (next_attempt_at, created_at, id)
  WHERE processed_at IS NULL AND failed_at IS NULL;

CREATE OR REPLACE FUNCTION public.claim_rozygram_notifications(
  p_worker_id uuid,
  p_batch_size integer DEFAULT 25
)
RETURNS TABLE (
  outbox_id uuid,
  message_id uuid,
  recipient_id uuid,
  conversation_id uuid,
  sender_id uuid,
  message_type text,
  devices jsonb
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required' USING errcode = '42501';
  END IF;
  IF p_worker_id IS NULL THEN
    RAISE EXCEPTION 'worker_id is required' USING errcode = '22023';
  END IF;
  IF p_batch_size IS NULL OR p_batch_size < 1 OR p_batch_size > 100 THEN
    RAISE EXCEPTION 'batch_size must be between 1 and 100' USING errcode = '22023';
  END IF;

  RETURN QUERY
  WITH candidates AS (
    SELECT o.id
    FROM private.notification_outbox AS o
    WHERE o.processed_at IS NULL
      AND o.failed_at IS NULL
      AND o.next_attempt_at <= now()
      AND (o.locked_at IS NULL OR o.locked_at < now() - interval '10 minutes')
    ORDER BY o.next_attempt_at, o.created_at, o.id
    FOR UPDATE SKIP LOCKED
    LIMIT p_batch_size
  ),
  claimed AS (
    UPDATE private.notification_outbox AS o
       SET locked_at = now(),
           locked_by = p_worker_id,
           attempts = o.attempts + 1
      FROM candidates AS c
     WHERE o.id = c.id
    RETURNING o.id, o.message_id, o.recipient_id
  )
  SELECT
    c.id,
    c.message_id,
    c.recipient_id,
    m.conversation_id,
    m.sender_id,
    m.message_type,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'device_id', d.id,
          'token', d.token,
          'platform', d.platform
        )
      ) FILTER (WHERE d.id IS NOT NULL),
      '[]'::jsonb
    )
  FROM claimed AS c
  JOIN public.messages AS m ON m.id = c.message_id
  LEFT JOIN public.device_tokens AS d ON d.user_id = c.recipient_id
  GROUP BY c.id, c.message_id, c.recipient_id, m.conversation_id, m.sender_id, m.message_type;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finish_rozygram_notification(
  p_outbox_id uuid,
  p_worker_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  changed integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required' USING errcode = '42501';
  END IF;

  UPDATE private.notification_outbox
     SET processed_at = now(),
         locked_at = NULL,
         locked_by = NULL,
         last_error = NULL
   WHERE id = p_outbox_id
     AND locked_by = p_worker_id
     AND processed_at IS NULL
     AND failed_at IS NULL;
  GET DIAGNOSTICS changed = ROW_COUNT;
  RETURN changed = 1;
END;
$function$;

CREATE OR REPLACE FUNCTION public.retry_rozygram_notification(
  p_outbox_id uuid,
  p_worker_id uuid,
  p_error text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  changed integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required' USING errcode = '42501';
  END IF;

  UPDATE private.notification_outbox
     SET last_error = left(coalesce(p_error, 'Notification delivery failed'), 1000),
         failed_at = CASE WHEN attempts >= 8 THEN now() ELSE NULL END,
         next_attempt_at = CASE
           WHEN attempts >= 8 THEN next_attempt_at
           ELSE now() + make_interval(secs => LEAST(21600, 30 * (2 ^ LEAST(attempts, 10))::integer))
         END,
         locked_at = NULL,
         locked_by = NULL
   WHERE id = p_outbox_id
     AND locked_by = p_worker_id
     AND processed_at IS NULL
     AND failed_at IS NULL;
  GET DIAGNOSTICS changed = ROW_COUNT;
  RETURN changed = 1;
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_rozygram_notifications(uuid, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finish_rozygram_notification(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.retry_rozygram_notification(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.claim_rozygram_notifications(uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.finish_rozygram_notification(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.retry_rozygram_notification(uuid, uuid, text) TO service_role;
