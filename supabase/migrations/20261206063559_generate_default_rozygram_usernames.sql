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
  if desired_username is null then
    desired_username := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
  end if;

  desired_display_name := coalesce(
    nullif(new.raw_user_meta_data ->> 'display_name', ''),
    nullif(new.raw_user_meta_data ->> 'full_name', ''),
    'Пользователь'
  );

  insert into public.profiles (id, username, display_name)
  values (new.id, desired_username, desired_display_name)
  on conflict (id) do nothing;

  return new;
end;
$$;

revoke all on function private.handle_new_auth_user() from public;
