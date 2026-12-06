create or replace function private.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  desired_username text;
  desired_display_name text;
begin
  desired_username := nullif(new.raw_user_meta_data ->> 'username', '');
  if desired_username !~ '^[A-Za-z0-9_]{3,30}$' then
    desired_username := null;
  end if;

  desired_display_name := coalesce(
    nullif(new.raw_user_meta_data ->> 'display_name', ''),
    nullif(new.raw_user_meta_data ->> 'full_name', ''),
    ''
  );

  insert into public.profiles (id, username, display_name)
  values (new.id, desired_username, desired_display_name)
  on conflict (id) do nothing;

  return new;
end;
$$;

revoke all on function private.handle_new_auth_user() from public;

drop trigger if exists on_auth_user_created_rozygram on auth.users;
create trigger on_auth_user_created_rozygram
after insert on auth.users
for each row execute function private.handle_new_auth_user();
