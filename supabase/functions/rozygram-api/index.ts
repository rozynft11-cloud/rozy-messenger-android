import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, PATCH, DELETE, OPTIONS",
};

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}
function badRequest(message: string) { return json({ error: message }, 400); }

async function readJsonObject(req: Request): Promise<any | null> {
  const maxBytes = 262144;
  const declaredLength = Number(req.headers.get("content-length") || "0");
  if (Number.isFinite(declaredLength) && declaredLength > maxBytes) return null;
  if (!req.body) return null;
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const value = JSON.parse(new TextDecoder().decode(bytes));
    if (!value || typeof value !== "object" || Array.isArray(value)) return null;
    return value;
  } catch {
    try { await reader.cancel(); } catch { /* stream already closed */ }
    return null;
  }
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const url = new URL(req.url);
  const rawPath = url.pathname.startsWith("/rozygram-api/") ? url.pathname.slice("/rozygram-api".length) : url.pathname;
  const path = rawPath.endsWith("/") ? rawPath.slice(0, -1) : rawPath;
  if (path === "/health" && req.method === "GET") {
    const healthUrl = Deno.env.get("SUPABASE_URL") || "";
    const healthAnonKey = Deno.env.get("SUPABASE_ANON_KEY") || "";
    if (!healthUrl || !healthAnonKey) {
      return json({ service: "Rozygram API", status: "degraded", database: "unknown", api_version: "v1" }, 503);
    }
    try {
      const healthClient = createClient(healthUrl, healthAnonKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { data: databaseCheck, error: databaseError } = await healthClient.rpc("rozygram_healthcheck");
      if (databaseError || !databaseCheck) {
        return json({ service: "Rozygram API", status: "degraded", database: "unavailable", api_version: "v1" }, 503);
      }
      return json({
        service: "Rozygram API",
        status: "online",
        database: "online",
        push_provider_configured: Boolean(Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON")),
        api_version: "v1",
      });
    } catch {
      return json({ service: "Rozygram API", status: "degraded", database: "unavailable", api_version: "v1" }, 503);
    }
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !anonKey) return json({ error: "Server configuration is incomplete" }, 503);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await supabase.auth.getUser();
  const user = authData.user;
  if (authError || !user) return json({ error: "Invalid or expired session" }, 401);

  const routeKey = path.startsWith("/v1/conversations/") ? "/v1/conversations" : path.split("/").slice(0, 3).join("/");
  const { data: rateAllowed, error: rateError } = await supabase.rpc("consume_api_rate_limit", {
    route_key: routeKey,
    max_requests: 120,
  });
  if (rateError) return json({ error: "Rate limit service unavailable" }, 503);
  if (!rateAllowed) return json({ error: "Too many requests. Try again in a minute." }, 429);

  try {
    if (path === "/v1/me" && req.method === "GET") {
      const { data, error } = await supabase.from("profiles")
        .select("id, username, display_name, avatar_url, bio, created_at, last_seen_at")
        .eq("id", user.id).single();
      if (error) return json({ error: error.message }, 400);
      return json({ profile: data });
    }
    if (path === "/v1/me" && req.method === "PATCH") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      const { data, error } = await supabase.rpc("update_my_profile", {
        new_username: body.username ?? null,
        new_display_name: body.display_name ?? null,
        new_bio: body.bio ?? null,
      });
      if (error) return json({ error: error.message }, 400);
      const { data: profile, error: profileError } = await supabase.from("profiles")
        .select("id, username, display_name, avatar_url, bio, created_at, last_seen_at")
        .eq("id", user.id).single();
      if (profileError) return json({ error: profileError.message }, 400);
      return json({ profile });
    }
    if (path === "/v1/inbox" && req.method === "GET") {
      const { data, error } = await supabase.rpc("get_my_conversations");
      if (error) return json({ error: error.message }, 400);
      return json({ conversations: data ?? [] });
    }
    if (path === "/v1/direct" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.peer_id !== "string") return badRequest("peer_id is required");
      const { data, error } = await supabase.rpc("create_direct_conversation", { peer_id: body.peer_id });
      if (error) return json({ error: error.message }, 400);
      return json({ conversation: data }, 201);
    }
    if (path === "/v1/groups" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.title !== "string" || !body.title.trim()) return badRequest("title is required");
      if (!Array.isArray(body.member_ids)) return badRequest("member_ids must be an array");
      if (body.member_ids.length > 200) return badRequest("A group can contain at most 200 invited members");
      if (new Set(body.member_ids.filter((id: string) => id !== user.id)).size > 199) return badRequest("A group can contain at most 200 total members");
      if (body.member_ids.some((id: unknown) => typeof id !== "string")) return badRequest("member_ids must contain user ID strings");
      const { data, error } = await supabase.rpc("create_group_conversation", {
        group_title: body.title.trim().slice(0, 100), member_ids: body.member_ids,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ conversation: data }, 201);
    }
    if (path === "/v1/messages" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string") return badRequest("conversation_id is required");
      if (typeof body.body !== "string" || !body.body.trim()) return badRequest("body is required");
      if (body.body.length > 20000) return badRequest("Message is too long");
      const messageType = body.message_type ?? "text";
      if (!["text", "image", "video", "audio", "file"].includes(messageType)) return badRequest("Unsupported message_type");
      const { data, error } = await supabase.from("messages").insert({
        conversation_id: body.conversation_id, sender_id: user.id, body: body.body,
        message_type: messageType,
        media_path: typeof body.media_path === "string" ? body.media_path : null,
        reply_to: typeof body.reply_to === "string" ? body.reply_to : null,
      }).select("id, conversation_id, sender_id, body, message_type, media_path, reply_to, created_at, edited_at").single();
      if (error) return json({ error: error.message }, 400);
      return json({ message: data }, 201);
    }
    const messagesMatch = path.match(/^\/v1\/conversations\/([0-9a-f-]+)\/messages$/i);
    if (messagesMatch && req.method === "GET") {
      const requestedLimit = Number(url.searchParams.get("limit") ?? "50");
      if (!Number.isInteger(requestedLimit) || requestedLimit < 1) {
        return badRequest("limit must be a positive integer");
      }
      const limit = Math.min(requestedLimit, 100);
      let messagesQuery = supabase.from("messages")
        .select("id, conversation_id, sender_id, body, message_type, media_path, reply_to, created_at, edited_at")
        .eq("conversation_id", messagesMatch[1]).is("deleted_at", null);

      const before = url.searchParams.get("before");
      const beforeId = url.searchParams.get("before_id");
      if (beforeId && (!before || Number.isNaN(Date.parse(before)) ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(beforeId))) {
        return badRequest("before and a valid before_id cursor must be supplied together");
      }
      if (beforeId && before) {
        const cursorTime = Date.parse(before);
        if (Number.isNaN(cursorTime)) return badRequest("before must be a valid timestamp");
        const safeBefore = new Date(cursorTime).toISOString();
        messagesQuery = messagesQuery.or(
          "created_at.lt." + safeBefore + ",and(created_at.eq." + safeBefore + ",id.lt." + beforeId + ")"
        );
      } else if (before) {
        const cursorTime = Date.parse(before);
        if (Number.isNaN(cursorTime)) return badRequest("before must be a valid timestamp");
        messagesQuery = messagesQuery.lt("created_at", new Date(cursorTime).toISOString());
      }

      const { data, error } = await messagesQuery
        .order("created_at", { ascending: false })
        .order("id", { ascending: false })
        .limit(limit + 1);
      if (error) return json({ error: error.message }, 400);

      const rows = data ?? [];
      const hasMore = rows.length > limit;
      const page = rows.slice(0, limit);
      const messages = page.reverse();
      const oldest = messages[0] ?? null;
      return json({
        messages,
        has_more: hasMore,
        next_cursor: hasMore && oldest
          ? { created_at: oldest.created_at, id: oldest.id }
          : null,
      });
    }

    if (path === "/v1/search" && req.method === "GET") {
      const term = (url.searchParams.get("q") ?? "").trim().replace(/[^\p{L}\p{N}_ ]/gu, "").slice(0, 30);
      if (term.length < 2) return badRequest("Search query must contain at least 2 characters");
      const { data, error } = await supabase.from("profiles")
        .select("id, username, display_name, avatar_url, bio")
        .or("username.ilike.%"+term+"%,display_name.ilike.%"+term+"%")
        .neq("id", user.id).limit(30);
      if (error) return json({ error: error.message }, 400);
      return json({ users: data ?? [] });
    }
    if (path === "/v1/messages/edit" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string" || typeof body.body !== "string") return badRequest("message_id and body are required");
      const { error } = await supabase.rpc("edit_own_message", { p_message_id: body.message_id, p_body: body.body });
      if (error) return json({ error: error.message }, 400);
      return json({ updated: true });
    }
    if (path === "/v1/messages/delete" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string") return badRequest("message_id is required");
      const { error } = await supabase.rpc("soft_delete_own_message", { p_message_id: body.message_id });
      if (error) return json({ error: error.message }, 400);
      return json({ deleted: true });
    }
    if (path === "/v1/messages/read" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string") return badRequest("conversation_id is required");
      const { error } = await supabase.rpc("mark_conversation_read", { p_conversation_id: body.conversation_id });
      if (error) return json({ error: error.message }, 400);
      return json({ read: true });
    }
    if (path === "/v1/reactions" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string" || typeof body.emoji !== "string") return badRequest("message_id and emoji are required");
      const { data, error } = await supabase.from("message_reactions")
        .upsert({ message_id: body.message_id, user_id: user.id, emoji: body.emoji }, { onConflict: "message_id,user_id,emoji" })
        .select("message_id,user_id,emoji,created_at").single();
      if (error) return json({ error: error.message }, 400);
      return json({ reaction: data }, 201);
    }
    if (path === "/v1/reactions/remove" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string" || typeof body.emoji !== "string") return badRequest("message_id and emoji are required");
      const { error } = await supabase.from("message_reactions")
        .delete().eq("message_id", body.message_id).eq("user_id", user.id).eq("emoji", body.emoji);
      if (error) return json({ error: error.message }, 400);
      return json({ removed: true });
    }
    if (path === "/v1/devices" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.token !== "string" || body.token.length < 10 || body.token.length > 4096) return badRequest("A valid push token is required");
      if (body.platform !== "android" && body.platform !== "ios") return badRequest("platform must be android or ios");
      const platform = body.platform;
      const { data, error } = await supabase.from("device_tokens")
        .upsert({ user_id: user.id, token: body.token, platform }, { onConflict: "token" })
        .select("id, platform, created_at").single();
      if (error) return json({ error: error.message }, 400);
      return json({ device: data }, 201);
    }
    if (path === "/v1/presence" && req.method === "POST") {
      const { data, error } = await supabase.rpc("update_my_presence");
      if (error) return json({ error: error.message }, 400);
      return json({ last_seen_at: data });
    }
    const pinMatch = path.match(/^\/v1\/conversations\/([0-9a-f-]+)\/pins$/i);
    if (pinMatch && req.method === "GET") {
      const { data, error } = await supabase.from("pinned_messages")
        .select("conversation_id,message_id,pinned_by,created_at,messages(id,sender_id,body,message_type,created_at)")
        .eq("conversation_id", pinMatch[1]).order("created_at", { ascending: false }).limit(100);
      if (error) return json({ error: error.message }, 400);
      return json({ pins: data ?? [] });
    }
    if (pinMatch && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string") return badRequest("message_id is required");
      const { data, error } = await supabase.from("pinned_messages")
        .insert({ conversation_id: pinMatch[1], message_id: body.message_id, pinned_by: user.id })
        .select("conversation_id,message_id,pinned_by,created_at").single();
      if (error) return json({ error: error.message }, 400);
      return json({ pin: data }, 201);
    }
    if (pinMatch && req.method === "DELETE") {
      const messageId = url.searchParams.get("message_id");
      if (!messageId) return badRequest("message_id query parameter is required");
      const { error } = await supabase.from("pinned_messages")
        .delete().eq("conversation_id", pinMatch[1]).eq("message_id", messageId);
      if (error) return json({ error: error.message }, 400);
      return json({ unpinned: true });
    }

    if (path === "/v1/media/upload-url" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string" || typeof body.file_name !== "string" || typeof body.mime_type !== "string") {
        return badRequest("conversation_id, file_name and mime_type are required");
      }
      const size = Number(body.size_bytes);
      if (!Number.isSafeInteger(size) || size < 1 || size > 52428800) return badRequest("File size must be between 1 byte and 50 MB");
      const allowedMime = /^(image\/(jpeg|png|webp|gif)|video\/(mp4|webm|quicktime)|audio\/(mpeg|mp4|ogg|wav|webm)|application\/(pdf|zip|octet-stream|msword|vnd\.openxmlformats-officedocument\.wordprocessingml\.document|vnd\.ms-excel|vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet|vnd\.ms-powerpoint|vnd\.openxmlformats-officedocument\.presentationml\.presentation)|text\/plain)$/i;
      if (!allowedMime.test(body.mime_type)) return badRequest("Unsupported file type");
      const { data: membership, error: membershipError } = await supabase.from("conversation_members")
        .select("conversation_id").eq("conversation_id", body.conversation_id).eq("user_id", user.id).maybeSingle();
      if (membershipError || !membership) return json({ error: "Conversation not found" }, 404);
      const safeName = body.file_name.replace(/[^a-zA-Z0-9._-]/g, "_").slice(0, 100);
      const storagePath = body.conversation_id + "/" + user.id + "/" + crypto.randomUUID() + "-" + safeName;
      const { data, error } = await supabase.storage.from("rozygram-media").createSignedUploadUrl(storagePath);
      if (error) return json({ error: error.message }, 400);
      return json({ path: storagePath, token: data.token, signed_url: data.signedUrl, bucket: "rozygram-media" });
    }
    if (path === "/v1/media/attach" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.message_id !== "string" || typeof body.conversation_id !== "string" || typeof body.path !== "string" ||
          typeof body.file_name !== "string" || typeof body.mime_type !== "string") {
        return badRequest("message_id, conversation_id, path, file_name and mime_type are required");
      }
      if (!body.path.startsWith(body.conversation_id + "/" + user.id + "/")) return json({ error: "Invalid media path" }, 403);
      const pathParts = body.path.split("/");
      if (pathParts.length !== 3 || !pathParts[2]) return badRequest("Invalid media path");
      const { data: uploadedFiles, error: storageListError } = await supabase.storage
        .from("rozygram-media")
        .list(pathParts[0] + "/" + pathParts[1], { search: pathParts[2], limit: 10 });
      if (storageListError) return json({ error: "Unable to verify uploaded media" }, 400);
      const uploadedFile = (uploadedFiles ?? []).find((file: any) => file.name === pathParts[2]);
      if (!uploadedFile) return json({ error: "Uploaded file was not found" }, 404);
      const { data: targetMessage, error: targetMessageError } = await supabase.from("messages")
        .select("id,conversation_id,sender_id").eq("id", body.message_id).maybeSingle();
      if (targetMessageError || !targetMessage || targetMessage.sender_id !== user.id ||
          targetMessage.conversation_id !== body.conversation_id) {
        return json({ error: "Message not found or not owned by current user in this conversation" }, 403);
      }
      const size = Number(body.size_bytes);
      if (!Number.isSafeInteger(size) || size < 1 || size > 52428800) return badRequest("Invalid file size");
      const actualSize = Number(uploadedFile.metadata?.size ?? uploadedFile.metadata?.contentLength);
      const actualMime = String(uploadedFile.metadata?.mimetype ?? uploadedFile.metadata?.contentType ?? "").toLowerCase();
      if (!Number.isSafeInteger(actualSize) || actualSize !== size) return badRequest("Uploaded file size does not match metadata");
      if (!actualMime || actualMime !== body.mime_type.toLowerCase()) return badRequest("Uploaded file type does not match metadata");
      const { data, error } = await supabase.from("message_attachments").insert({
        message_id: body.message_id, uploaded_by: user.id, storage_path: body.path,
        file_name: body.file_name.slice(0, 255), mime_type: body.mime_type.slice(0, 120), size_bytes: size,
        width: Number.isInteger(body.width) ? body.width : null,
        height: Number.isInteger(body.height) ? body.height : null,
        duration_ms: Number.isInteger(body.duration_ms) ? body.duration_ms : null,
      }).select("id,message_id,storage_path,file_name,mime_type,size_bytes,created_at").single();
      if (error) return json({ error: error.message }, 400);
      return json({ attachment: data }, 201);
    }
    if (path === "/v1/media/download-url" && req.method === "GET") {
      const storagePath = url.searchParams.get("path");
      if (!storagePath) return badRequest("path is required");
      const { data: attachment, error: attachmentError } = await supabase.from("message_attachments")
        .select("id,storage_path").eq("storage_path", storagePath).maybeSingle();
      if (attachmentError || !attachment) return json({ error: "Media not found" }, 404);
      const { data, error } = await supabase.storage.from("rozygram-media").createSignedUrl(attachment.storage_path, 300);
      if (error) return json({ error: error.message }, 400);
      return json({ signed_url: data.signedUrl, expires_in: 300 });
    }

    if (path === "/v1/channels" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.title !== "string" || !body.title.trim()) return badRequest("title is required");
      const { data, error } = await supabase.rpc("create_channel", {
        channel_title: body.title.trim().slice(0, 100),
        channel_description: typeof body.description === "string" ? body.description.slice(0, 1024) : "",
      });
      if (error) return json({ error: error.message }, 400);
      return json({ channel_id: data }, 201);
    }
    if (path === "/v1/conversations/members/add" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string" || typeof body.user_id !== "string") return badRequest("conversation_id and user_id are required");
      const { error } = await supabase.rpc("add_conversation_member", {
        target_conversation_id: body.conversation_id, new_member_id: body.user_id,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ added: true });
    }
    if (path === "/v1/conversations/members/remove" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string" || typeof body.user_id !== "string") return badRequest("conversation_id and user_id are required");
      const { error } = await supabase.rpc("remove_conversation_member", {
        target_conversation_id: body.conversation_id, target_user_id: body.user_id,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ removed: true });
    }
    if (path === "/v1/conversations/settings" && req.method === "PATCH") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string") return badRequest("conversation_id is required");
      const { error } = await supabase.rpc("update_conversation_settings", {
        target_conversation_id: body.conversation_id,
        new_title: typeof body.title === "string" ? body.title : null,
        new_description: typeof body.description === "string" ? body.description : null,
        new_public_username: typeof body.public_username === "string" ? body.public_username : null,
        new_is_public: typeof body.is_public === "boolean" ? body.is_public : null,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ updated: true });
    }
    if (path === "/v1/conversations/settings" && req.method === "GET") {
      const conversationId = url.searchParams.get("conversation_id");
      if (!conversationId) return badRequest("conversation_id is required");
      const { data, error } = await supabase.from("conversation_settings")
        .select("conversation_id,description,public_username,is_public,created_at,updated_at")
        .eq("conversation_id", conversationId).maybeSingle();
      if (error) return json({ error: error.message }, 400);
      return json({ settings: data });
    }

    if (path === "/v1/channels/search" && req.method === "GET") {
      const term = (url.searchParams.get("q") ?? "").trim().replace(/[^\p{L}\p{N}_ ]/gu, "").slice(0, 32);
      if (term.length < 2) return badRequest("Search query must contain at least 2 characters");
      const { data, error } = await supabase.from("conversation_settings")
        .select("conversation_id,description,public_username,conversations!inner(id,title,kind)")
        .eq("is_public", true)
        .or("public_username.ilike.%"+term+"%,description.ilike.%"+term+"%").limit(50);
      if (error) return json({ error: error.message }, 400);
      return json({ channels: data ?? [] });
    }

    if (path === "/v1/reactions" && req.method === "GET") {
      const messageId = url.searchParams.get("message_id");
      if (!messageId) return badRequest("message_id is required");
      const { data, error } = await supabase.from("message_reactions")
        .select("message_id,user_id,emoji,created_at").eq("message_id", messageId).limit(100);
      if (error) return json({ error: error.message }, 400);
      return json({ reactions: data ?? [] });
    }
    if (path === "/v1/messages/attachments" && req.method === "GET") {
      const messageId = url.searchParams.get("message_id");
      if (!messageId) return badRequest("message_id is required");
      const { data, error } = await supabase.from("message_attachments")
        .select("id,message_id,storage_path,file_name,mime_type,size_bytes,width,height,duration_ms,created_at")
        .eq("message_id", messageId).order("created_at", { ascending: true }).limit(100);
      if (error) return json({ error: error.message }, 400);
      return json({ attachments: data ?? [] });
    }

    if (path === "/v1/invites" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string") return badRequest("conversation_id is required");
      const maxUses = Number.isInteger(body.max_uses) ? body.max_uses : 100;
      const expiresAt = typeof body.expires_at === "string" ? body.expires_at : null;
      const { data, error } = await supabase.rpc("create_conversation_invite", {
        target_conversation_id: body.conversation_id,
        invite_max_uses: maxUses,
        invite_expires_at: expiresAt,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ invite_code: data }, 201);
    }
    if (path === "/v1/invites/join" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.invite_code !== "string") return badRequest("invite_code is required");
      const { data, error } = await supabase.rpc("join_conversation_invite", { invite: body.invite_code });
      if (error) return json({ error: error.message }, 400);
      return json({ conversation_id: data }, 200);
    }
    if (path === "/v1/invites/revoke" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.invite_code !== "string") return badRequest("invite_code is required");
      const { error } = await supabase.rpc("revoke_conversation_invite", { invite: body.invite_code });
      if (error) return json({ error: error.message }, 400);
      return json({ revoked: true });
    }

    if (path === "/v1/blocks" && req.method === "GET") {
      const { data, error } = await supabase.from("user_blocks")
        .select("blocked_id,created_at,profiles!user_blocks_blocked_id_fkey(username,display_name,avatar_url)")
        .eq("blocker_id", user.id).order("created_at", { ascending: false }).limit(100);
      if (error) return json({ error: error.message }, 400);
      return json({ blocks: data ?? [] });
    }
    if (path === "/v1/blocks" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.user_id !== "string" || body.user_id === user.id) return badRequest("A different user_id is required");
      const { error } = await supabase.from("user_blocks")
        .upsert({ blocker_id: user.id, blocked_id: body.user_id }, { onConflict: "blocker_id,blocked_id" });
      if (error) return json({ error: error.message }, 400);
      return json({ blocked: true }, 201);
    }
    if (path === "/v1/blocks" && req.method === "DELETE") {
      const blockedId = url.searchParams.get("user_id");
      if (!blockedId) return badRequest("user_id is required");
      const { error } = await supabase.from("user_blocks")
        .delete().eq("blocker_id", user.id).eq("blocked_id", blockedId);
      if (error) return json({ error: error.message }, 400);
      return json({ unblocked: true });
    }

    if (path === "/v1/conversations/members/role" && req.method === "POST") {
      const body = await readJsonObject(req);
      if (!body) return badRequest("A valid JSON object under 256 KB is required");
      if (typeof body.conversation_id !== "string" || typeof body.user_id !== "string" ||
          !["admin", "member"].includes(body.role)) {
        return badRequest("conversation_id, user_id and role (admin/member) are required");
      }
      const { error } = await supabase.rpc("set_conversation_member_role", {
        target_conversation_id: body.conversation_id,
        target_user_id: body.user_id,
        new_role: body.role,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ updated: true });
    }

    if (path === "/v1/conversations/members" && req.method === "GET") {
      const conversationId = url.searchParams.get("conversation_id");
      if (!conversationId) return badRequest("conversation_id is required");
      const { data, error } = await supabase.from("conversation_members")
        .select("user_id,role,joined_at,last_read_at,profiles!conversation_members_user_id_fkey(username,display_name,avatar_url,bio)")
        .eq("conversation_id", conversationId).order("joined_at", { ascending: true }).limit(500);
      if (error) return json({ error: error.message }, 400);
      return json({ members: data ?? [] });
    }
    return json({ error: "Route not found" }, 404);
  } catch {
    return json({ error: "Invalid request" }, 400);
  }
});
