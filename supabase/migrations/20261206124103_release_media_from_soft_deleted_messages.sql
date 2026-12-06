create or replace function public.get_orphaned_rozygram_media(p_limit integer default 500)
returns table(storage_path text)
language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  if p_limit is null or p_limit<1 or p_limit>1000 then raise exception 'Limit must be between 1 and 1000' using errcode='22023'; end if;
  return query
  select o.name from storage.objects o
  where o.bucket_id='rozygram-media' and o.created_at<now()-interval '7 days' and o.is_delete_marker is not true
    and not exists(select 1 from public.messages m where m.media_path=o.name and m.deleted_at is null)
    and not exists(select 1 from public.message_attachments a join public.messages m on m.id=a.message_id where a.storage_path=o.name and m.deleted_at is null)
  order by o.created_at,o.name limit p_limit;
end;
$function$;
