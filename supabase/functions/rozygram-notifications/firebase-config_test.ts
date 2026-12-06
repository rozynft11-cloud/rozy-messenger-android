import { assertEquals } from "jsr:@std/assert@1";
import { parseFirebaseServiceAccount } from "./firebase-config.ts";

const valid = {
  project_id: "rozygram-prod-123",
  client_email: "firebase-adminsdk@example.iam.gserviceaccount.com",
  private_key: "-----BEGIN PRIVATE KEY-----\\nZmFrZQ==\\n-----END PRIVATE KEY-----",
};

Deno.test("accepts a structurally valid Firebase service account", () => {
  assertEquals(parseFirebaseServiceAccount(JSON.stringify(valid)), {
    project_id: valid.project_id,
    client_email: valid.client_email,
    private_key: valid.private_key,
  });
});

Deno.test("accepts Google's fixed OAuth token endpoint", () => {
  assertEquals(parseFirebaseServiceAccount(JSON.stringify({
    ...valid,
    token_uri: "https://oauth2.googleapis.com/token",
  }))?.project_id, valid.project_id);
});

Deno.test("rejects malformed, incomplete, and non-object secrets", () => {
  for (const raw of ["", "{", "[]", "null", JSON.stringify({ project_id: valid.project_id })]) {
    assertEquals(parseFirebaseServiceAccount(raw), null);
  }
});

Deno.test("rejects custom token endpoints to prevent signed assertion exfiltration", () => {
  assertEquals(parseFirebaseServiceAccount(JSON.stringify({
    ...valid,
    token_uri: "https://attacker.example/token",
  })), null);
});

Deno.test("rejects invalid project IDs, service-account emails, and private keys", () => {
  for (const candidate of [
    { ...valid, project_id: "../other-project" },
    { ...valid, client_email: "admin@example.com" },
    { ...valid, private_key: "not a PEM key" },
  ]) {
    assertEquals(parseFirebaseServiceAccount(JSON.stringify(candidate)), null);
  }
});
