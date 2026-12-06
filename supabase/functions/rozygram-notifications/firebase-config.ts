export type FirebaseServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

const GOOGLE_OAUTH_TOKEN_URI = "https://oauth2.googleapis.com/token";

export function parseFirebaseServiceAccount(raw: string): FirebaseServiceAccount | null {
  let value: unknown;
  try {
    value = JSON.parse(raw);
  } catch {
    return null;
  }

  if (value === null || typeof value !== "object" || Array.isArray(value)) return null;
  const account = value as Record<string, unknown>;
  const projectId = account.project_id;
  const clientEmail = account.client_email;
  const privateKey = account.private_key;
  const tokenUri = account.token_uri;

  if (typeof projectId !== "string"
    || !/^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(projectId)) return null;
  if (typeof clientEmail !== "string"
    || !/^[^@\\s]+@[^@\\s]+\\.iam\\.gserviceaccount\\.com$/.test(clientEmail)) return null;
  if (typeof privateKey !== "string"
    || !/-----BEGIN PRIVATE KEY-----[\\s\\S]+-----END PRIVATE KEY-----/.test(privateKey.replace(/\\\\n/g, "\\n"))) {
    return null;
  }
  if (tokenUri !== undefined && tokenUri !== GOOGLE_OAUTH_TOKEN_URI) return null;

  return { project_id: projectId, client_email: clientEmail, private_key: privateKey };
}
