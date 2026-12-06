import { createClient } from "npm:@supabase/supabase-js@2.49.1";

type Device = { device_id: string; token: string; platform: string };
type NotificationJob = {
  outbox_id: string;
  message_id: string;
  recipient_id: string;
  conversation_id: string;
  sender_id: string;
  message_type: string;
  devices: Device[] | string;
};
type FirebaseServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
};

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://rozygram.app",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-rozygram-worker-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

let cachedFcmToken = "";
let cachedFcmTokenExpiresAt = 0;

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}

function base64UrlEncodeBytes(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function base64UrlEncodeText(value: string): string {
  return base64UrlEncodeBytes(new TextEncoder().encode(value));
}

async function getFcmAccessToken(account: FirebaseServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedFcmToken && cachedFcmTokenExpiresAt > now + 90) return cachedFcmToken;

  const tokenUri = account.token_uri || "https://oauth2.googleapis.com/token";
  const privateKeyPem = account.private_key.replace(/\\n/g, "\n").trim();
  const match = privateKeyPem.match(/-----BEGIN PRIVATE KEY-----([\s\S]+?)-----END PRIVATE KEY-----/);
  if (!match) throw new Error("Firebase service account private key is invalid");

  const keyBytes = Uint8Array.from(atob(match[1].replace(/\s/g, "")), (c) => c.charCodeAt(0));
  const privateKey = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const issuedAt = now;
  const header = base64UrlEncodeText(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64UrlEncodeText(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: tokenUri,
    iat: issuedAt,
    exp: issuedAt + 3600,
  }));
  const unsignedAssertion = header + "." + claims;
  const signature = new Uint8Array(await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    privateKey,
    new TextEncoder().encode(unsignedAssertion),
  ));
  const assertion = unsignedAssertion + "." + base64UrlEncodeBytes(signature);

  const response = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const result = await response.json();
  if (!response.ok || typeof result.access_token !== "string") {
    throw new Error("Firebase OAuth token request failed: HTTP " + response.status);
  }

  cachedFcmToken = result.access_token;
  cachedFcmTokenExpiresAt = now + Math.max(300, Number(result.expires_in) || 3600);
  return cachedFcmToken;
}

async function sendFcmPush(
  account: FirebaseServiceAccount,
  accessToken: string,
  job: NotificationJob,
  device: Device,
): Promise<"sent" | "unregistered"> {
  const endpoint = "https://fcm.googleapis.com/v1/projects/"
    + encodeURIComponent(account.project_id) + "/messages:send";
  const response = await fetch(endpoint, {
    method: "POST",
    headers: {
      "Authorization": "Bearer " + accessToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      message: {
        token: device.token,
        notification: {
          title: "Новое сообщение",
          body: "Вам пришло новое сообщение в Rozygram",
        },
        data: {
          type: "message",
          conversation_id: job.conversation_id,
          message_id: job.message_id,
        },
        android: { priority: "HIGH" },
      },
    }),
  });

  if (response.ok) return "sent";
  const errorBody = await response.text();
  if (errorBody.includes("UNREGISTERED")) return "unregistered";
  throw new Error("FCM delivery failed: HTTP " + response.status);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const workerToken = req.headers.get("x-rozygram-worker-token") || "";
  if (!serviceRoleKey || !workerToken) {
    return json({ error: "Worker authentication required" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  if (!supabaseUrl) return json({ error: "Database configuration is missing" }, 503);

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: workerAuthorized, error: workerAuthError } = await supabase.rpc(
    "verify_rozygram_notification_worker_secret",
    { p_secret: workerToken },
  );
  if (workerAuthError || workerAuthorized !== true) {
    return json({ error: "Worker authentication failed" }, 401);
  }

  const firebaseJson = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") || "";
  if (!firebaseJson) {
    // Keep the scheduled worker healthy while push delivery awaits Firebase setup.
    // No jobs are claimed until a provider is configured, so queued notifications remain safe.
    return json({ ok: true, waiting_for_provider_configuration: true, claimed: 0 });
  }

  let account: FirebaseServiceAccount;
  try {
    account = JSON.parse(firebaseJson) as FirebaseServiceAccount;
    if (!account.project_id || !account.client_email || !account.private_key) {
      return json({ error: "Firebase service account configuration is incomplete" }, 503);
    }
  } catch {
    return json({ error: "Firebase service account JSON is invalid" }, 503);
  }

  let batchSize = 25;
  try {
    const body = await req.json();
    if (body && body.batch_size !== undefined) {
      const requested = Number(body.batch_size);
      if (!Number.isInteger(requested) || requested < 1 || requested > 100) {
        return json({ error: "batch_size must be between 1 and 100" }, 400);
      }
      batchSize = requested;
    }
  } catch {
    // An empty request body is a valid request for the default batch size.
  }

  const workerId = crypto.randomUUID();
  const { data: jobsData, error: claimError } = await supabase.rpc(
    "claim_rozygram_notifications",
    { p_worker_id: workerId, p_batch_size: batchSize },
  );
  if (claimError) return json({ error: "Could not claim notification batch" }, 503);

  const jobs = (jobsData || []) as NotificationJob[];
  let delivered = 0;
  let retried = 0;
  let staleClaims = 0;
  let fcmAccessToken = "";

  for (const job of jobs) {
    try {
      const devices = Array.isArray(job.devices)
        ? job.devices
        : JSON.parse(String(job.devices || "[]")) as Device[];

      if (devices.length > 0) {
        if (!fcmAccessToken) fcmAccessToken = await getFcmAccessToken(account);
        for (const device of devices) {
          const result = await sendFcmPush(account, fcmAccessToken, job, device);
          if (result === "unregistered") {
            await supabase.from("device_tokens").delete().eq("id", device.device_id);
          }
        }
      }

      const { data: finished, error: finishError } = await supabase.rpc(
        "finish_rozygram_notification",
        { p_outbox_id: job.outbox_id, p_worker_id: workerId },
      );
      if (finishError || finished !== true) staleClaims++;
      else delivered++;
    } catch (error) {
      const message = error instanceof Error ? error.message : "Push delivery failed";
      const { data: retriedRow, error: retryError } = await supabase.rpc(
        "retry_rozygram_notification",
        {
          p_outbox_id: job.outbox_id,
          p_worker_id: workerId,
          p_error: message.slice(0, 1000),
        },
      );
      if (retryError || retriedRow !== true) staleClaims++;
      else retried++;
    }
  }

  const { count: failedCount } = await supabase
    .from("notification_outbox")
    .select("id", { count: "exact", head: true })
    .not("failed_at", "is", null);

  const terminalFailures = failedCount || 0;
  return json({
    ok: true,
    claimed: jobs.length,
    delivered,
    retry_scheduled: retried,
    stale_claims: staleClaims,
    terminal_failures_total: terminalFailures,
  });
});
