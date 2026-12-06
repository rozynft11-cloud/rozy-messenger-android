// Shared server-side media policy. Keep in sync with the private Storage bucket and
// public.message_attachments database constraints.
export const MAX_MEDIA_FILE_SIZE_BYTES = 50 * 1024 * 1024;

export const ALLOWED_MEDIA_MIME_TYPES = new Set<string>([
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/gif",
  "video/mp4",
  "video/webm",
  "audio/mpeg",
  "audio/mp4",
  "audio/ogg",
  "audio/webm",
  "application/pdf",
  "text/plain",
  "application/zip",
  "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.ms-excel",
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  "application/x-zip-compressed",
  "application/octet-stream",
]);

export function sanitizeMediaFileName(value: string): string {
  const sanitized = value
    .normalize("NFC")
    .replace(/[^\p{L}\p{N}._-]/gu, "_")
    .replace(/_+/g, "_")
    .slice(0, 100);
  return sanitized || "file";
}
