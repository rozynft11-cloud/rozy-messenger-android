const RATE_LIMIT_ROUTE_PREFIXES = [
  "/v1/conversations",
  "/v1/messages",
  "/v1/reactions",
  "/v1/media",
  "/v1/channels",
  "/v1/invites",
] as const;

export function getRateLimitRouteKey(path: string): string {
  for (const prefix of RATE_LIMIT_ROUTE_PREFIXES) {
    if (path === prefix || path.startsWith(prefix + "/")) return prefix;
  }
  const segments = path.split("/");
  return segments.length >= 3 ? segments.slice(0, 3).join("/") : path;
}
