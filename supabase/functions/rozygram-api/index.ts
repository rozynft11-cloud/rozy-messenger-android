import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, PATCH, OPTIONS",
};

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}

function badRequest(message: string) {
  return json({ error: message }, 400);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const url = new URL(req.url);
  const path = url.pathname.replace(/\\/+$/, "") || "/";
  if (path === "/health" && req.method === "GET") {
    return json({ service: "Rozygram API", status: "online", version: 1 });
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return json({ error: "Authentication required" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !anonKey) {
    return json({ error: "Server configuration is incomplete" }, 503);
  }

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authData, error: authError } = await supabase.auth.getUser();
  const user = authData.user;
  if (authError || !user) return json({ error: "Invalid or expired session" }, 401);

  try {
    if (path === "/v1/me" && req.method === "GET") {
      const { data, error } = await supabase
        .from("profiles")
        .select("id, username, display_name, avatar_url, bio, created_at, last_seen_at")
        .eq("id", user.id)
        .single();
      if (error) return json({ error: error.message }, 400);
      return json({ profile: data });
    }

    if (path === "/v1/me" && req.method === "PATCH") {
      const body = await req.json();
      const { data, error } = await supabase.rpc("update_my_profile", {
        new_username: body.username ?? null,
        new_display_name: body.display_name ?? null,
        new_bio: body.bio ?? null,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ profile: data });
    }

    if (path === "/v1/inbox" && req.method === "GET") {
      const { data, error } = await supabase.rpc("get_my_conversations");
      if (error) return json({ error: error.message }, 400);
      return json({ conversations: data ?? [] });
    }

    if (path === "/v1/direct" && req.method === "POST") {
      const body = await req.json();
      if (typeof body.peer_id !== "string") return badRequest("peer_id is required");
      const { data, error } = await supabase.rpc("create_direct_conversation", {
        peer_id: body.peer_id,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ conversation: data }, 201);
    }

    if (path === "/v1/groups" && req.method === "POST") {
      const body = await req.json();
      if (typeof body.title !== "string" || !body.title.trim()) {
        return badRequest("title is required");
      }
      if (!Array.isArray(body.member_ids)) return badRequest("member_ids must be an array");
      const { data, error } = await supabase.rpc("create_group_conversation", {
        group_title: body.title.trim().slice(0, 100),
        member_ids: body.member_ids,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ conversation: data }, 201);
    }

    if (path === "/v1/messages" && req.method === "POST") {
      const body = await req.json();
      if (typeof body.conversation_id !== "string") {
        return badRequest("conversation_id is required");
      }
      if (typeof body.body !== "string" || !body.body.trim()) {
        return badRequest("body is required");
      }
      if (body.body.length > 20000) return badRequest("Message is too long");
      const messageType = body.message_type ?? "text";
      if (!["text", "image", "video", "audio", "file"].includes(messageType)) {
        return badRequest("Unsupported message_type");
      }
      const { data, error } = await supabase
        .from("messages")
        .insert({
          conversation_id: body.conversation_id,
          sender_id: user.id,
          body: body.body,
          message_type: messageType,
          media_path: typeof body.media_path === "string" ? body.media_path : null,
          reply_to: typeof body.reply_to === "string" ? body.reply_to : null,
        })
        .select("id, conversation_id, sender_id, body, message_type, media_path, reply_to, created_at, edited_at")
        .single();
      if (error) return json({ error: error.message }, 400);
      return json({ message: data }, 201);
    }

    const messagesMatch = path.match(/^\/v1\/conversations\/([0-9a-f-]+)\/messages$/i);
    if (messagesMatch && req.method === "GET") {
      const limit = Math.min(Math.max(Number(url.searchParams.get("limit") ?? "50"), 1), 100);
      const { data, error } = await supabase
        .from("messages")
        .select("id, conversation_id, sender_id, body, message_type, media_path, reply_to, created_at, edited_at")
        .eq("conversation_id", messagesMatch[1])
        .is("deleted_at", null)
        .order("created_at", { ascending: false })
        .limit(limit);
      if (error) return json({ error: error.message }, 400);
      return json({ messages: (data ?? []).reverse() });
    }

    return json({ error: "Route not found" }, 404);
  } catch {
    return json({ error: "Invalid request" }, 400);
  }
});
