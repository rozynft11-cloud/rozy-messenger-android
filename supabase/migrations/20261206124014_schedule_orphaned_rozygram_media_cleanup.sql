create or replace function public.get_orphaned_rozygram_media(p_limit integer default 500)
returns table(storage_path text)
language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  if p_limit is null or p_limit<1 or p_limit>1000 then raise exception 'Limit must be between 1 and 1000' using errcode='22023'; end if;
  return query
  select o.name from storage.objects o
  where o.bucket_id='rozygram-media' and o.created_at<now()-interval '24 hours' and o.is_delete_marker is not true
    and not exists(select 1 from public.messages m where m.media_path=o.name)
    and not exists(select 1 from public.message_attachments a where a.storage_path=o.name)
  order by o.created_at,o.name limit p_limit;
end;
$function$;
revoke all on function public.get_orphaned_rozygram_media(integer) from public,anon,authenticated;
grant execute on function public.get_orphaned_rozygram_media(integer) to service_role;
do $schedule$
begin
  if not exists(select 1 from cron.job where jobname='rozygram-media-orphan-cleanup') then
    perform cron.schedule('rozygram-media-orphan-cleanup','17 4 * * *',
      $command$select net.http_post(
        url := 'https://jdspifgirznhyhcxtkdi.supabase.co/functions/v1/rozygram-media-cleanup',
        headers := jsonb_build_object('Content-Type','application/json','apikey','sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC',
          'x-rozygram-worker-token',(select decrypted_secret from vault.decrypted_secrets where name='rozygram-notifications-worker' limit 1)),
        body := '{"batch_size":500}'::jsonb,timeout_milliseconds := 60000
      );$command$);
  end if;
end;
$schedule$;
