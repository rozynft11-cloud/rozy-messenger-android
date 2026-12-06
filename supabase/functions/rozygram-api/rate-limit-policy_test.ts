import { assertEquals } from "jsr:@std/assert@1";
import { getRateLimitRouteKey } from "./rate-limit-policy.ts";

Deno.test("normalizes nested message endpoints to the allowed messages bucket", () => {
  for (const path of [
    "/v1/messages",
    "/v1/messages/edit",
    "/v1/messages/delete",
    "/v1/messages/read",
    "/v1/messages/attachments",
  ]) assertEquals(getRateLimitRouteKey(path), "/v1/messages");
});

Deno.test("normalizes nested feature endpoints to their allowed buckets", () => {
  const cases: [string, string][] = [
    ["/v1/reactions/remove", "/v1/reactions"],
    ["/v1/channels/search", "/v1/channels"],
    ["/v1/invites/join", "/v1/invites"],
    ["/v1/invites/revoke", "/v1/invites"],
    ["/v1/media/upload-url", "/v1/media"],
    ["/v1/media/attach", "/v1/media"],
    ["/v1/conversations/abc/messages", "/v1/conversations"],
    ["/v1/conversations/members/add", "/v1/conversations"],
  ];
  for (const [path, expected] of cases) assertEquals(getRateLimitRouteKey(path), expected);
});

Deno.test("does not collapse unrelated top-level route families", () => {
  assertEquals(getRateLimitRouteKey("/v1/me"), "/v1/me");
  assertEquals(getRateLimitRouteKey("/v1/inbox"), "/v1/inbox");
  assertEquals(getRateLimitRouteKey("/v1/devices"), "/v1/devices");
});
