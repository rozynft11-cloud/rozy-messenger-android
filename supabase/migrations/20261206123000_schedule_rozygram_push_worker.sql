-- Turn the message outbox into a self-scheduled push dispatcher.
-- The only reusable worker credential is generated inside Vault; it is never
-- returned to the migration caller or placed in source control.

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE TABLE IF NOT EXISTS private.notification_worker_secrets (
  secret_name text PRIMARY KEY,
  secret_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.notification_worker_secrets ENABLE ROW LEVEL SECURITY;

DO $vault_setup$
DECLARE
  worker_secret text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM vault.decrypted_secrets
    WHERE name = 'rozygram-notifications-worker'
  ) THEN
    worker_secret := encode(extensions.gen_random_bytes(32), 'hex');
    PERFORM vault.create_secret(
      worker_secret,
      'rozygram-notifications-worker',
      'Private credential used by pg_cron to invoke the Rozygram notification dispatcher',
      NULL
    );
  END IF;

  INSERT INTO private.notification_worker_secrets(secret_name, secret_hash)
  SELECT
    'notifications',
    encode(extensions.digest(decrypted_secret, 'sha256'), 'hex')
  FROM vault.decrypted_secrets
  WHERE name = 'rozygram-notifications-worker'
  ON CONFLICT (secret_name) DO UPDATE
    SET secret_hash = EXCLUDED.secret_hash;
END;
$vault_setup$;

CREATE OR REPLACE FUNCTION public.verify_rozygram_notification_worker_secret(p_secret text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT auth.role() = 'service_role'
     AND EXISTS (
       SELECT 1
       FROM private.notification_worker_secrets AS s
       WHERE s.secret_name = 'notifications'
         AND s.secret_hash = encode(
           extensions.digest(coalesce(p_secret, ''), 'sha256'),
           'hex'
         )
     );
$function$;

REVOKE ALL ON FUNCTION public.verify_rozygram_notification_worker_secret(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.verify_rozygram_notification_worker_secret(text)
  TO service_role;

DO $cron_setup$
DECLARE
  command_text text;
BEGIN
  IF EXISTS (
    SELECT 1 FROM cron.job
    WHERE jobname = 'rozygram-notification-dispatch'
  ) THEN
    PERFORM cron.unschedule('rozygram-notification-dispatch');
  END IF;

  command_text := $dispatch$
    SELECT net.http_post(
      url := 'https://jdspifgirznhyhcxtkdi.supabase.co/functions/v1/rozygram-notifications',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', 'sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC',
        'x-rozygram-worker-token',
          (SELECT decrypted_secret
             FROM vault.decrypted_secrets
            WHERE name = 'rozygram-notifications-worker'
            LIMIT 1)
      ),
      body := '{"batch_size":50}'::jsonb,
      timeout_milliseconds := 10000
    );
  $dispatch$;

  PERFORM cron.schedule(
    'rozygram-notification-dispatch',
    '* * * * *',
    command_text
  );
END;
$cron_setup$;
