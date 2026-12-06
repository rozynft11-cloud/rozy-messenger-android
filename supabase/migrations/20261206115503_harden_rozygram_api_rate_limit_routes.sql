CREATE OR REPLACE FUNCTION public.consume_api_rate_limit(route_key text, max_requests integer DEFAULT 120)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  current_user_id uuid := auth.uid();
  bucket_start timestamptz := date_trunc('minute', now());
  current_count integer;
  allowed_routes constant text[] := ARRAY[
    '/v1/me',
    '/v1/inbox',
    '/v1/direct',
    '/v1/groups',
    '/v1/messages',
    '/v1/conversations',
    '/v1/search',
    '/v1/reactions',
    '/v1/devices',
    '/v1/presence',
    '/v1/media',
    '/v1/channels',
    '/v1/invites',
    '/v1/blocks'
  ];
BEGIN
  IF current_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING errcode = '42501';
  END IF;

  IF route_key IS NULL OR NOT (route_key = ANY(allowed_routes)) THEN
    RAISE EXCEPTION 'Invalid route key' USING errcode = '22023';
  END IF;

  -- The public API uses a fixed limit of 120/minute. Never allow callers
  -- to raise the server-side limit by invoking this RPC directly.
  IF max_requests IS NULL OR max_requests < 1 OR max_requests > 120 THEN
    RAISE EXCEPTION 'Invalid rate limit' USING errcode = '22023';
  END IF;

  INSERT INTO private.api_rate_limits(user_id, route_key, window_start, request_count)
  VALUES (current_user_id, route_key, bucket_start, 1)
  ON CONFLICT (user_id, route_key, window_start)
  DO UPDATE SET request_count = private.api_rate_limits.request_count + 1
  RETURNING request_count INTO current_count;

  IF current_count % 100 = 0 THEN
    DELETE FROM private.api_rate_limits
    WHERE user_id = current_user_id
      AND window_start < now() - interval '1 day';
  END IF;

  RETURN current_count <= 120;
END;
$function$;
