create or replace function private.cleanup_rozygram_expired_records()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  expired_invites integer := 0;
  old_rate_limits integer := 0;
  old_processed_notifications integer := 0;
  old_failed_notifications integer := 0;
begin
  delete from private.conversation_invites
  where (expires_at is not null and expires_at < now() - interval '30 days')
     or (revoked_at is not null and revoked_at < now() - interval '30 days');
  get diagnostics expired_invites = row_count;
  delete from private.api_rate_limits
  where window_start < now() - interval '2 days';
  get diagnostics old_rate_limits = row_count;
  delete from private.notification_outbox
  where processed_at is not null and processed_at < now() - interval '30 days';
  get diagnostics old_processed_notifications = row_count;
  delete from private.notification_outbox
  where failed_at is not null and failed_at < now() - interval '90 days';
  get diagnostics old_failed_notifications = row_count;
  return jsonb_build_object(
    'expired_invites_deleted', expired_invites,
    'old_rate_limit_rows_deleted', old_rate_limits,
    'processed_notifications_deleted', old_processed_notifications,
    'old_failed_notifications_deleted', old_failed_notifications
  );
end;
$function$;
revoke all on function private.cleanup_rozygram_expired_records() from public, anon, authenticated;
grant execute on function private.cleanup_rozygram_expired_records() to service_role;
do $schedule$
begin
  if not exists (select 1 from cron.job where jobname = 'rozygram-daily-cleanup') then
    perform cron.schedule('rozygram-daily-cleanup','17 3 * * *',
      $command$select private.cleanup_rozygram_expired_records();$command$);
  end if;
end;
$schedule$;