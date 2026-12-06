
create or replace function private.handle_new_rozygram_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  safe_display_name text;
begin
  safe_display_name := left(
    btrim(coalesce(new.raw_user_meta_data ->> 'display_name', '')),
    64
  );

  insert into public.profiles (id, username, display_name, bio)
  values (new.id, null, safe_display_name, '')
  on conflict (id) do nothing;

  return new;
end;
$function$;

revoke all on function private.handle_new_rozygram_user() from public;
revoke all on function private.handle_new_rozygram_user() from anon;
revoke all on function private.handle_new_rozygram_user() from authenticated;

drop trigger if exists on_auth_user_created_rozygram_profile on auth.users;
create trigger on_auth_user_created_rozygram_profile
after insert on auth.users
for each row execute function private.handle_new_rozygram_user();