create or replace function public.update_my_presence()
returns timestamptz
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  updated_at timestamptz;
begin
  update public.profiles
  set last_seen_at = now()
  where id = auth.uid()
  returning last_seen_at into updated_at;
  return updated_at;
end;
$$;

revoke all on function public.update_my_presence() from public, anon;
grant execute on function public.update_my_presence() to authenticated;
