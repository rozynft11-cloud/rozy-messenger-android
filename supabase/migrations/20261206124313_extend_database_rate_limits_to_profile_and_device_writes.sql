create or replace function private.consume_internal_rate_limit(p_route_key text,p_max_requests integer)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare current_user_id uuid:=auth.uid(); current_count integer;
begin
  if auth.role() is not distinct from 'service_role' then return true; end if;
  if current_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_route_key not in ('internal:conversation_create','internal:invite_create','internal:membership_add','internal:message_send','internal:media_attach','internal:reaction_write','internal:profile_update','internal:block_write','internal:device_write','internal:conversation_settings','internal:pin_write','internal:read_cursor')
     or p_max_requests is null or p_max_requests<1 or p_max_requests>120 then raise exception 'Invalid internal rate limit configuration' using errcode='22023'; end if;
  insert into private.api_rate_limits(user_id,route_key,window_start,request_count) values(current_user_id,p_route_key,date_trunc('minute',now()),1)
  on conflict(user_id,route_key,window_start) do update set request_count=private.api_rate_limits.request_count+1 returning request_count into current_count;
  return current_count<=p_max_requests;
end;
$function$;

create or replace function private.enforce_rozygram_profile_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:profile_update',20) then raise exception 'Profile update rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_profile_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_profile_rate_limit on public.profiles;
create trigger enforce_rozygram_profile_rate_limit before update of username,display_name,avatar_url,bio on public.profiles for each row execute function private.enforce_rozygram_profile_rate_limit();

create or replace function private.enforce_rozygram_block_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:block_write',30) then raise exception 'Block update rate limit exceeded' using errcode='P0001'; end if;
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
revoke all on function private.enforce_rozygram_block_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_block_rate_limit on public.user_blocks;
create trigger enforce_rozygram_block_rate_limit before insert or delete on public.user_blocks for each row execute function private.enforce_rozygram_block_rate_limit();

create or replace function private.enforce_rozygram_device_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:device_write',20) then raise exception 'Device registration rate limit exceeded' using errcode='P0001'; end if;
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
revoke all on function private.enforce_rozygram_device_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_device_rate_limit on public.device_tokens;
create trigger enforce_rozygram_device_rate_limit before insert or update or delete on public.device_tokens for each row execute function private.enforce_rozygram_device_rate_limit();

create or replace function private.enforce_rozygram_settings_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:conversation_settings',30) then raise exception 'Conversation settings rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_settings_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_settings_rate_limit on public.conversation_settings;
create trigger enforce_rozygram_settings_rate_limit before insert or update on public.conversation_settings for each row execute function private.enforce_rozygram_settings_rate_limit();

create or replace function private.enforce_rozygram_pin_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:pin_write',60) then raise exception 'Pinned message rate limit exceeded' using errcode='P0001'; end if;
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
revoke all on function private.enforce_rozygram_pin_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_pin_rate_limit on public.pinned_messages;
create trigger enforce_rozygram_pin_rate_limit before insert or delete on public.pinned_messages for each row execute function private.enforce_rozygram_pin_rate_limit();

create or replace function private.enforce_rozygram_read_cursor_rate_limit()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is not null and not private.consume_internal_rate_limit('internal:read_cursor',120) then raise exception 'Read cursor update rate limit exceeded' using errcode='P0001'; end if;
  return new;
end;
$function$;
revoke all on function private.enforce_rozygram_read_cursor_rate_limit() from public,anon,authenticated;
drop trigger if exists enforce_rozygram_read_cursor_rate_limit on public.conversation_members;
create trigger enforce_rozygram_read_cursor_rate_limit before update of last_read_at on public.conversation_members for each row execute function private.enforce_rozygram_read_cursor_rate_limit();
