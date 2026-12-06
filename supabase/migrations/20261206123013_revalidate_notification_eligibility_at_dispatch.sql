create or replace function public.claim_rozygram_notifications(p_worker_id uuid,p_batch_size integer default 25)
returns table(outbox_id uuid,message_id uuid,recipient_id uuid,conversation_id uuid,sender_id uuid,message_type text,devices jsonb)
language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  if p_worker_id is null then raise exception 'worker_id is required' using errcode='22023'; end if;
  if p_batch_size is null or p_batch_size<1 or p_batch_size>100 then raise exception 'batch_size must be between 1 and 100' using errcode='22023'; end if;
  update private.notification_outbox o
     set processed_at=now(),last_error='Skipped: recipient is no longer eligible for this notification',locked_at=null,locked_by=null
    from public.messages m
   where m.id=o.message_id and o.processed_at is null and o.failed_at is null and o.next_attempt_at<=now()
     and (o.locked_at is null or o.locked_at<now()-interval '10 minutes')
     and (m.deleted_at is not null
       or not exists(select 1 from public.conversation_members cm where cm.conversation_id=m.conversation_id and cm.user_id=o.recipient_id)
       or exists(select 1 from public.user_blocks b where (b.blocker_id=m.sender_id and b.blocked_id=o.recipient_id) or (b.blocker_id=o.recipient_id and b.blocked_id=m.sender_id)));
  return query
  with candidates as (
    select o.id from private.notification_outbox o join public.messages m on m.id=o.message_id
    where o.processed_at is null and o.failed_at is null and o.next_attempt_at<=now()
      and (o.locked_at is null or o.locked_at<now()-interval '10 minutes')
      and m.deleted_at is null
      and exists(select 1 from public.conversation_members cm where cm.conversation_id=m.conversation_id and cm.user_id=o.recipient_id)
      and not exists(select 1 from public.user_blocks b where (b.blocker_id=m.sender_id and b.blocked_id=o.recipient_id) or (b.blocker_id=o.recipient_id and b.blocked_id=m.sender_id))
    order by o.next_attempt_at,o.created_at,o.id for update of o skip locked limit p_batch_size
  ), claimed as (
    update private.notification_outbox o set locked_at=now(),locked_by=p_worker_id,attempts=o.attempts+1
    from candidates c where o.id=c.id returning o.id,o.message_id,o.recipient_id
  )
  select c.id,c.message_id,c.recipient_id,m.conversation_id,m.sender_id,m.message_type,
    coalesce(jsonb_agg(jsonb_build_object('device_id',d.id,'token',d.token,'platform',d.platform)) filter(where d.id is not null),'[]'::jsonb)
  from claimed c join public.messages m on m.id=c.message_id
  left join public.device_tokens d on d.user_id=c.recipient_id
  group by c.id,c.message_id,c.recipient_id,m.conversation_id,m.sender_id,m.message_type;
end;
$function$;
revoke all on function public.claim_rozygram_notifications(uuid,integer) from public,anon,authenticated;
grant execute on function public.claim_rozygram_notifications(uuid,integer) to service_role;
