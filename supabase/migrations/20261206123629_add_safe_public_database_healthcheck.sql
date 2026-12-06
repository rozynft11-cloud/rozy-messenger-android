create or replace function public.rozygram_healthcheck()
returns timestamptz
language sql
stable
security invoker
set search_path to ''
as $function$
  select now();
$function$;

revoke all on function public.rozygram_healthcheck() from public;
grant execute on function public.rozygram_healthcheck() to anon,authenticated;
