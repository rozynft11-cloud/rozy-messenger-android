export type MessagePayloadInput = Record<string, unknown>;

export type ValidatedMessagePayload = {
  conversation_id: string;
  body: string;
  message_type: "text" | "image" | "video" | "audio" | "file";
  media_path: string | null;
  reply_to: string | null;
};

export function validateMessagePayload(
  input: MessagePayloadInput,
): { ok: true; value: ValidatedMessagePayload } | { ok: false; error: string } {
  if (typeof input.conversation_id !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(input.conversation_id)) {
    return { ok: false, error: "conversation_id must be a valid UUID" };
  }

  const messageType = input.message_type ?? "text";
  if (typeof messageType !== "string" ||
      !["text", "image", "video", "audio", "file"].includes(messageType)) {
    return { ok: false, error: "Unsupported message_type" };
  }

  const body = input.body ?? "";
  if (typeof body !== "string") {
    return { ok: false, error: "body must be a string" };
  }
  if (body.length > 20000) {
    return { ok: false, error: "Message is too long" };
  }

  const mediaPath = input.media_path ?? null;
  if (mediaPath !== null && (typeof mediaPath !== "string" || mediaPath.length < 1 || mediaPath.length > 512)) {
    return { ok: false, error: "media_path must be a non-empty path of at most 512 characters" };
  }

  if (messageType === "text" && (!body.trim() || mediaPath !== null)) {
    return { ok: false, error: "Text messages require a non-empty body and cannot include media_path" };
  }
  if (messageType !== "text" && typeof mediaPath !== "string") {
    return { ok: false, error: "Media messages require media_path" };
  }

  const replyTo = input.reply_to ?? null;
  if (replyTo !== null && (typeof replyTo !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(replyTo))) {
    return { ok: false, error: "reply_to must be a valid UUID" };
  }

  return {
    ok: true,
    value: {
      conversation_id: input.conversation_id,
      body,
      message_type: messageType as ValidatedMessagePayload["message_type"],
      media_path: mediaPath as string | null,
      reply_to: replyTo as string | null,
    },
  };
}

export function isMessageUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

export function validateMessageEditPayload(
  input: MessagePayloadInput,
): { ok: true; value: { message_id: string; body: string } } | { ok: false; error: string } {
  if (!isMessageUuid(input.message_id)) {
    return { ok: false, error: "message_id must be a valid UUID" };
  }
  if (typeof input.body !== "string") {
    return { ok: false, error: "body must be a string" };
  }
  if (input.body.length > 20000) {
    return { ok: false, error: "Message is too long" };
  }
  return { ok: true, value: { message_id: input.message_id, body: input.body } };
}
