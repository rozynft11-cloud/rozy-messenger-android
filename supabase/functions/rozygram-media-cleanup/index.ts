import { createClient } from "npm:@supabase/supabase-js@2.49.1";

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok");
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  if (!supabaseUrl || !serviceRoleKey) {
    return json({ error: "Server configuration is incomplete" }, 503);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const workerSecret = req.headers.get("x-rozygram-worker-token") || "";
  if (!workerSecret) return json({ error: "Unauthorized" }, 401);
  const { data: authorized, error: authorizationError } = await supabase.rpc(
    "verify_rozygram_notification_worker_secret",
    { p_secret: workerSecret },
  );
  if (authorizationError || authorized !== true) {
    return json({ error: "Unauthorized" }, 401);
  }

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    body = {};
  }
  const batchSize = Number(body.batch_size ?? 500);
  if (!Number.isInteger(batchSize) || batchSize < 1 || batchSize > 1000) {
    return json({ error: "batch_size must be between 1 and 1000" }, 400);
  }

  const { data: orphanRows, error: queryError } = await supabase.rpc(
    "get_orphaned_rozygram_media",
    { p_limit: batchSize },
  );
  if (queryError) {
    return json({ error: "Unable to list orphaned media" }, 500);
  }

  const paths = (orphanRows ?? [])
    .map((row: { storage_path?: string }) => row.storage_path)
    .filter((path: unknown): path is string => typeof path === "string" && path.length > 0);

  if (paths.length === 0) {
    return json({ ok: true, scanned: 0, deleted: 0, failed_batches: 0 });
  }

  let deleted = 0;
  let failedBatches = 0;
  for (let offset = 0; offset < paths.length; offset += 100) {
    const batch = paths.slice(offset, offset + 100);
    const { data, error } = await supabase.storage.from("rozygram-media").remove(batch);
    if (error) {
      failedBatches += 1;
    } else {
      deleted += Array.isArray(data) ? data.length : batch.length;
    }
  }

  return json({
    ok: failedBatches === 0,
    scanned: paths.length,
    deleted,
    failed_batches: failedBatches,
  }, failedBatches === 0 ? 200 : 500);
});
