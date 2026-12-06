import { ALLOWED_MEDIA_MIME_TYPES, MAX_MEDIA_FILE_SIZE_BYTES, sanitizeMediaFileName } from "./media-policy.ts";

Deno.test("media size ceiling matches the 50 MiB private bucket", () => {
  if (MAX_MEDIA_FILE_SIZE_BYTES !== 52_428_800) {
    throw new Error("Expected a 50 MiB upload ceiling");
  }
});

Deno.test("API allowlist matches the exact supported Storage MIME types", () => {
  const expected = [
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
  ].sort();

  const actual = [...ALLOWED_MEDIA_MIME_TYPES].sort();
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error("API MIME allowlist differs from the bucket/DB policy");
  }
});

Deno.test("unsupported MIME variants cannot receive upload URLs", () => {
  for (const mime of ["video/quicktime", "audio/wav", "application/vnd.ms-powerpoint", "IMAGE/JPEG"]) {
    if (ALLOWED_MEDIA_MIME_TYPES.has(mime)) {
      throw new Error("Unexpected MIME type accepted: " + mime);
    }
  }
});

Deno.test("media filenames preserve international letters", () => {
  const actual = sanitizeMediaFileName("Фото_東京-ملف.png");
  if (actual !== "Фото_東京-ملف.png") throw new Error("International filename characters were not preserved");
});

Deno.test("media filenames cannot inject folder separators", () => {
  const actual = sanitizeMediaFileName("a/b\\c..png");
  if (actual.includes("/") || actual.includes(String.fromCharCode(92))) throw new Error("Path separator survived filename sanitization");
});

Deno.test("media filenames are NFC-normalized and length bounded", () => {
  const decomposed = "Cafe" + String.fromCharCode(0x0301) + ".png";
  if (sanitizeMediaFileName(decomposed) !== "Café.png") {
    throw new Error("Filename was not normalized to NFC");
  }
  if (sanitizeMediaFileName("a".repeat(150)).length !== 100) {
    throw new Error("Filename length was not capped at 100 characters");
  }
});

Deno.test("empty or fully stripped media filenames receive a safe fallback", () => {
  for (const value of ["", "\u0000"]) {
    if (sanitizeMediaFileName(value) !== "file") {
      throw new Error("Empty filename did not receive the safe fallback");
    }
  }
});
