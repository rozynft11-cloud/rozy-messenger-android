-- Run with the Supabase SQL editor or `supabase test db` after applying migrations.
-- These assertions are read-only and fail fast if a security invariant regresses.
do $tests$
begin
  if exists (
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relkind='r' and not c.relrowsecurity
  ) then raise exception 'FAIL: a public application table has RLS disabled'; end if;

  if has_table_privilege('authenticated','public.conversations','INSERT')
     or has_table_privilege('authenticated','public.conversation_members','INSERT')
     or has_table_privilege('authenticated','public.messages','UPDATE') then
    raise exception 'FAIL: a direct table write bypass is still granted';
  end if;

  if has_column_privilege('authenticated','public.profiles','last_seen_at','UPDATE')
     or has_column_privilege('authenticated','public.profiles','created_at','UPDATE') then
    raise exception 'FAIL: a server-owned profile timestamp is client-editable';
  end if;
  if not has_column_privilege('authenticated','public.profiles','bio','UPDATE') then
    raise exception 'FAIL: expected profile content update privilege is missing';
  end if;

  -- Client updates must be restricted to the exact editable columns. RLS row
  -- predicates alone do not prevent privilege changes on the same row.
  if has_column_privilege('authenticated','public.conversation_members','role','UPDATE')
     or has_column_privilege('authenticated','public.conversation_members','conversation_id','UPDATE')
     or has_column_privilege('authenticated','public.conversation_members','user_id','UPDATE')
     or has_column_privilege('authenticated','public.conversation_members','joined_at','UPDATE') then
    raise exception 'FAIL: clients can modify protected conversation membership fields';
  end if;

  if not has_column_privilege('authenticated','public.conversation_members','last_read_at','UPDATE') then
    raise exception 'FAIL: expected read-cursor update privilege is missing';
  end if;

  if has_column_privilege('authenticated','public.conversations','id','UPDATE')
     or has_column_privilege('authenticated','public.conversations','kind','UPDATE')
     or has_column_privilege('authenticated','public.conversations','created_by','UPDATE') then
    raise exception 'FAIL: clients can modify protected conversation identity fields';
  end if;

  if has_column_privilege('authenticated','public.messages','created_at','INSERT')
     and not exists(select 1 from pg_trigger where tgname='messages_set_server_managed_fields' and not tgisinternal) then
    raise exception 'FAIL: message creation timestamp is client-writable without its server trigger';
  end if;

  if has_column_privilege('authenticated','public.message_attachments','created_at','INSERT')
     and not exists(select 1 from pg_trigger where tgname='attachments_set_server_managed_fields' and not tgisinternal) then
    raise exception 'FAIL: attachment creation timestamp is client-writable without its server trigger';
  end if;

  if has_table_privilege('authenticated','public.message_attachments','UPDATE')
     or has_table_privilege('authenticated','public.pinned_messages','UPDATE')
     or has_table_privilege('anon','public.message_attachments','UPDATE')
     or has_table_privilege('anon','public.pinned_messages','UPDATE') then
    raise exception 'FAIL: direct attachment/pin UPDATE must be revoked from client roles';
  end if;

  -- Inspect relation ACLs (including inherited roles) rather than
  -- has_table_privilege(), which can conflate column grants with table grants.
  if exists (
    with recursive inherited_roles(role_oid) as (
      select oid from pg_roles where rolname = 'authenticated'
      union
      select am.roleid
      from pg_auth_members am
      join inherited_roles ir on am.member = ir.role_oid
    )
    select 1
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) acl
    where n.nspname = 'public'
      and c.relname in ('messages','message_attachments','pinned_messages')
      and acl.privilege_type = 'UPDATE'
      -- The table owner necessarily has UPDATE; only reject grants to
      -- PUBLIC or roles inherited by authenticated clients.
      and acl.grantee <> c.relowner
      and (acl.grantee = 0 or acl.grantee in (select role_oid from inherited_roles))
  ) then
    raise exception 'FAIL: a direct or inherited table-level UPDATE grant exists on protected content tables';
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.prosecdef
      and (has_function_privilege('anon',p.oid,'EXECUTE')
        or has_function_privilege('authenticated',p.oid,'EXECUTE'))
  ) then raise exception 'FAIL: a privileged SECURITY DEFINER function is still exposed in public'; end if;

  if has_schema_privilege('anon','private','USAGE') then
    raise exception 'FAIL: private implementation schema is exposed to anon';
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.prosecdef
      and not coalesce(p.proconfig @> array['search_path=""'],false)
  ) then raise exception 'FAIL: a private SECURITY DEFINER function lacks a fixed empty search_path'; end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.prosecdef
      and not has_function_privilege('service_role',p.oid,'EXECUTE')
  ) then raise exception 'FAIL: a service-only public SECURITY DEFINER function lost its service_role grant'; end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname in (
      'create_conversation','create_group_conversation','create_direct_conversation',
      'add_conversation_member','create_conversation_invite','join_conversation_invite',
      'edit_own_message','soft_delete_own_message','validate_rozygram_message_insert',
      'validate_rozygram_attachment_insert','consume_internal_rate_limit'
    ) and (not p.prosecdef or not coalesce(p.proconfig @> array['search_path=""'],false))
  ) then raise exception 'FAIL: a private privileged implementation lacks SECURITY DEFINER or a fixed search_path'; end if;

  if not exists(select 1 from pg_trigger where tgname='validate_rozygram_message_before_insert' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='validate_rozygram_attachment_before_insert' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='enforce_rozygram_conversation_create_rate_limit' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='enforce_rozygram_membership_add_rate_limit' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='enforce_rozygram_reaction_rate_limit' and not tgisinternal) then
    raise exception 'FAIL: a required integrity or rate-limit trigger is missing';
  end if;

  if not exists(select 1 from pg_trigger where tgname='messages_set_server_managed_fields' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='attachments_set_server_managed_fields' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='profiles_set_server_managed_fields' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='devices_set_server_managed_fields' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='validate_rozygram_reaction_before_write' and not tgisinternal) then
    raise exception 'FAIL: server-managed field or reaction validation trigger is missing';
  end if;

  if not exists(select 1 from pg_trigger where tgname='enforce_rozygram_storage_upload' and not tgisinternal) then
    raise exception 'FAIL: secure storage upload trigger is missing';
  end if;

  if not exists(
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname='enforce_rozygram_storage_upload'
      and p.prosecdef and coalesce(p.proconfig @> array['search_path=""'],false)
      and position('if new.bucket_id<>' in pg_get_functiondef(p.oid))>0
  ) then raise exception 'FAIL: storage guard is not a fixed-search-path private trigger function'; end if;

  if not exists(
    select 1 from pg_constraint
    where conrelid='public.device_tokens'::regclass
      and conname='device_tokens_platform_check'
      and pg_get_constraintdef(oid) like '%android%ios%'
  ) then raise exception 'FAIL: supported device platforms constraint is missing'; end if;

  if not exists(
    select 1 from pg_policies
    where schemaname='public' and tablename='device_tokens'
      and cmd='ALL'
      and coalesce(qual,'') like '%auth.uid%'
      and coalesce(qual,'') like '%user_id%'
      and coalesce(with_check,'') like '%auth.uid%'
      and coalesce(with_check,'') like '%user_id%'
  ) then raise exception 'FAIL: device-token management must remain scoped to the authenticated owner'; end if;

  if not exists(select 1 from pg_trigger where tgname='pins_set_server_managed_fields' and not tgisinternal)
     or not exists(select 1 from pg_trigger where tgname='blocks_set_server_managed_fields' and not tgisinternal) then
    raise exception 'FAIL: pin/block creation timestamps are not server-managed';
  end if;

  if not exists(
    select 1 from storage.buckets
    where id='rozygram-media' and not public and file_size_limit=52428800
  ) then raise exception 'FAIL: Rozygram media bucket must remain private with a 50 MB limit'; end if;

  if not exists(
    select 1 from pg_constraint
    where conrelid='public.message_attachments'::regclass
      and conname='message_attachments_size_bytes_check'
      and pg_get_constraintdef(oid) like '%52428800%'
  ) then raise exception 'FAIL: attachment metadata size limit must match the 50 MB storage bucket'; end if;

  if not exists(
    select 1 from pg_constraint
    where conrelid='public.message_attachments'::regclass
      and conname='message_attachments_mime_type_check'
      and pg_get_constraintdef(oid) like all (array[
        '%image/jpeg%',
        '%image/png%',
        '%image/webp%',
        '%image/gif%',
        '%video/mp4%',
        '%video/webm%',
        '%audio/mpeg%',
        '%audio/mp4%',
        '%audio/ogg%',
        '%audio/webm%',
        '%application/pdf%',
        '%text/plain%',
        '%application/zip%',
        '%application/msword%',
        '%application/vnd.openxmlformats-officedocument.wordprocessingml.document%',
        '%application/vnd.ms-excel%',
        '%application/vnd.openxmlformats-officedocument.spreadsheetml.sheet%',
        '%application/vnd.openxmlformats-officedocument.presentationml.presentation%',
        '%application/x-zip-compressed%',
        '%application/octet-stream%'
      ])
  ) then raise exception 'FAIL: attachment metadata MIME allowlist is incomplete or differs from Storage'; end if;

  if exists(
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects' and cmd='UPDATE'
      and 'authenticated'=any(roles)
  ) then raise exception 'FAIL: authenticated users must not be able to replace existing media objects'; end if;

  if not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and cmd='INSERT' and 'authenticated'=any(roles)
      and coalesce(with_check,'') like '%rozygram-media%'
      and coalesce(with_check,'') like '%foldername%'
      and coalesce(with_check,'') like '%auth.uid%'
      and coalesce(with_check,'') like '%conversation_members%')
     or not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and cmd='SELECT' and 'authenticated'=any(roles)
      and coalesce(qual,'') like '%rozygram-media%'
      and coalesce(qual,'') like '%messages%')
     or not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and cmd='DELETE' and 'authenticated'=any(roles)
      and coalesce(qual,'') like '%rozygram-media%'
      and coalesce(qual,'') like '%foldername%'
      and coalesce(qual,'') like '%auth.uid%'
      and coalesce(qual,'') like '%conversation_members%') then
    raise exception 'FAIL: scoped Rozygram media Storage policies are incomplete';
  end if;

  if has_function_privilege('authenticated','public.get_orphaned_rozygram_media(integer)','EXECUTE')
     or has_function_privilege('anon','public.get_orphaned_rozygram_media(integer)','EXECUTE')
     or not has_function_privilege('service_role','public.get_orphaned_rozygram_media(integer)','EXECUTE') then
    raise exception 'FAIL: orphan-media listing must be restricted to service_role';
  end if;

  if not exists(select 1 from pg_indexes where schemaname='public' and indexname='profiles_username_lower_uidx')
     or not exists(select 1 from pg_indexes where schemaname='public' and indexname='conversation_settings_public_username_lower_uidx')
     or not exists(select 1 from pg_indexes where schemaname='public' and indexname='messages_active_media_path_idx') then
    raise exception 'FAIL: a required identity/media index is missing';
  end if;

  if not exists(select 1 from cron.job where jobname='rozygram-notification-dispatch' and active)
     or not exists(select 1 from cron.job where jobname='rozygram-daily-cleanup' and active)
     or not exists(select 1 from cron.job where jobname='rozygram-media-orphan-cleanup' and active) then
    raise exception 'FAIL: a required scheduled backend worker is inactive';
  end if;
end;
$tests$;
