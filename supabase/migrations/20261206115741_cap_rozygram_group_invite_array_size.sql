CREATE OR REPLACE FUNCTION public.create_group_conversation(group_title text, member_ids uuid[])
RETURNS uuid
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
DECLARE
  current_user_id uuid := auth.uid();
  new_conversation_id uuid;
  requested_count integer;
BEGIN
  IF current_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF group_title IS NULL OR length(btrim(group_title)) < 1 OR length(group_title) > 80 THEN
    RAISE EXCEPTION 'Group title must be between 1 and 80 characters';
  END IF;
  IF coalesce(cardinality(member_ids), 0) > 200 THEN
    RAISE EXCEPTION 'A group can contain at most 200 invited members';
  END IF;

  SELECT count(DISTINCT requested.member_id) INTO requested_count
  FROM unnest(coalesce(member_ids, array[]::uuid[])) AS requested(member_id);
  IF requested_count > 200 THEN
    RAISE EXCEPTION 'A group can contain at most 200 invited members';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM unnest(coalesce(member_ids, array[]::uuid[])) AS requested(member_id)
    LEFT JOIN public.profiles p ON p.id = requested.member_id
    WHERE p.id IS NULL
  ) THEN
    RAISE EXCEPTION 'One or more members do not exist';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM unnest(coalesce(member_ids, array[]::uuid[])) AS requested(member_id)
    JOIN public.user_blocks b
      ON (b.blocker_id = current_user_id AND b.blocked_id = requested.member_id)
      OR (b.blocker_id = requested.member_id AND b.blocked_id = current_user_id)
  ) THEN
    RAISE EXCEPTION 'A selected member is unavailable';
  END IF;

  INSERT INTO public.conversations (kind, title, created_by)
  VALUES ('group', btrim(group_title), current_user_id)
  RETURNING id INTO new_conversation_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (new_conversation_id, current_user_id, 'owner');

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  SELECT new_conversation_id, requested.member_id, 'member'
  FROM (
    SELECT DISTINCT requested.member_id
    FROM unnest(coalesce(member_ids, array[]::uuid[])) AS requested(member_id)
    WHERE requested.member_id <> current_user_id
  ) requested;

  RETURN new_conversation_id;
END;
$function$;
