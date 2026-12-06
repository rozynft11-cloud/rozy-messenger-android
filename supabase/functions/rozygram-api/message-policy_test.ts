import { assertEquals } from "jsr:@std/assert@1";
import { isMessageUuid, validateMessageEditPayload, validateMessagePayload } from "./message-policy.ts";

const conversationId = "11111111-1111-4111-8111-111111111111";
const replyId = "22222222-2222-4222-8222-222222222222";

Deno.test("accepts a normal text message", () => {
  const result = validateMessagePayload({ conversation_id: conversationId, body: "hello" });
  assertEquals(result.ok, true);
  if (result.ok) {
    assertEquals(result.value.message_type, "text");
    assertEquals(result.value.media_path, null);
  }
});

Deno.test("accepts media messages without a caption", () => {
  for (const message_type of ["image", "video", "audio", "file"]) {
    const result = validateMessagePayload({
      conversation_id: conversationId,
      message_type,
      media_path: conversationId + "/user/file.bin",
    });
    assertEquals(result.ok, true);
    if (result.ok) assertEquals(result.value.body, "");
  }
});

Deno.test("accepts media messages with a caption and reply", () => {
  const result = validateMessagePayload({
    conversation_id: conversationId,
    message_type: "image",
    media_path: conversationId + "/user/photo.jpg",
    body: "caption",
    reply_to: replyId,
  });
  assertEquals(result.ok, true);
  if (result.ok) assertEquals(result.value.reply_to, replyId);
});

Deno.test("rejects empty text messages", () => {
  assertEquals(validateMessagePayload({ conversation_id: conversationId, body: "  " }).ok, false);
});

Deno.test("rejects media messages without a path", () => {
  assertEquals(validateMessagePayload({ conversation_id: conversationId, message_type: "image" }).ok, false);
});

Deno.test("rejects text messages with a media path", () => {
  assertEquals(validateMessagePayload({
    conversation_id: conversationId,
    body: "hello",
    media_path: conversationId + "/user/file.bin",
  }).ok, false);
});

Deno.test("rejects invalid conversation and reply UUIDs", () => {
  assertEquals(validateMessagePayload({ conversation_id: "bad", body: "hello" }).ok, false);
  assertEquals(validateMessagePayload({
    conversation_id: conversationId,
    body: "hello",
    reply_to: "bad",
  }).ok, false);
});

Deno.test("rejects oversized body and media path", () => {
  assertEquals(validateMessagePayload({ conversation_id: conversationId, body: "x".repeat(20001) }).ok, false);
  assertEquals(validateMessagePayload({
    conversation_id: conversationId,
    message_type: "file",
    media_path: "x".repeat(513),
  }).ok, false);
});

Deno.test("accepts bounded message edits and permits clearing a caption", () => {
  const result = validateMessageEditPayload({ message_id: replyId, body: "" });
  assertEquals(result.ok, true);
  if (result.ok) assertEquals(result.value.body, "");
});

Deno.test("rejects malformed or oversized message edits", () => {
  assertEquals(validateMessageEditPayload({ message_id: "bad", body: "edited" }).ok, false);
  assertEquals(validateMessageEditPayload({ message_id: replyId, body: "x".repeat(20001) }).ok, false);
  assertEquals(validateMessageEditPayload({ message_id: replyId, body: 123 }).ok, false);
});

Deno.test("UUID helper rejects non-string and malformed identifiers", () => {
  assertEquals(isMessageUuid(null), false);
  assertEquals(isMessageUuid("not-a-uuid"), false);
  assertEquals(isMessageUuid(replyId), true);
});
