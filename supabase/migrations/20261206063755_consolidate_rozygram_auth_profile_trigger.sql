create or replace function private.handle_new_user()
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
    nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
    nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''),
    nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
    'Пользователь'
  );

  insert into public.profiles (id, username, display_name)
  values (new.id, desired_username, desired_display_name)
  on conflict (id) do update
    set username = coalesce(public.profiles.username, excluded.username),
        display_name = case
          when public.profiles.display_name is null or public.profiles.display_name = ''
            then excluded.display_name
          else public.profiles.display_name
        end;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created_rozygram on auth.users;
drop trigger if exists on_auth_user_created_rozygram_profile on auth.users;
drop trigger if exists on_rozygram_auth_user_created on auth.users;

revoke all on function private.handle_new_user() from public;
