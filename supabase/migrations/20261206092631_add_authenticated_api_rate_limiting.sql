
create table if not exists private.api_rate_limits (
  user_id uuid not null references auth.users(id) on delete cascade,
  route_key text not null,
  window_start timestamptz not null,
  request_count integer not null default 0,
  primary key(user_id,route_key,window_start)
);
revoke all on private.api_rate_limits from public, anon, authenticated;
grant select,insert,update,delete on private.api_rate_limits to service_role;

create or replace function public.consume_api_rate_limit(route_key text, max_requests integer default 120)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  bucket_start timestamptz := date_trunc('minute', now());
  current_count integer;
begin
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if route_key is null or length(route_key) < 1 or length(route_key) > 80 then
    raise exception 'Invalid route key' using errcode='22023';
  end if;
  if max_requests < 1 or max_requests > 600 then
    raise exception 'Invalid rate limit' using errcode='22023';
  end if;
  insert into private.api_rate_limits(user_id,route_key,window_start,request_count)
  values(current_user_id,route_key,bucket_start,1)
  on conflict(user_id,route_key,window_start)
  do update set request_count = private.api_rate_limits.request_count + 1
  returning request_count into current_count;
  return current_count <= max_requests;
end;
$$;
revoke all on function public.consume_api_rate_limit(text,integer) from public, anon;
grant execute on function public.consume_api_rate_limit(text,integer) to authenticated;