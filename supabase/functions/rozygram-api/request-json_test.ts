import { readJsonObject } from "./request-json.ts";

const makeRequest = (body?: string, headers?: HeadersInit) =>
  new Request("https://rozygram.test/api", {
    method: "POST",
    headers,
    ...(body === undefined ? {} : { body }),
  });

Deno.test("accepts a JSON object", async () => {
  const result = await readJsonObject(makeRequest('{"username":"rozy","enabled":true}'));
  if (!result || result.username !== "rozy" || result.enabled !== true) {
    throw new Error("Valid JSON object was not parsed");
  }
});

Deno.test("rejects empty body, arrays, primitives and malformed JSON", async () => {
  for (const body of ["", "[]", "null", "false", "42", '"text"', "{"]) {
    const result = await readJsonObject(makeRequest(body));
    if (result !== null) throw new Error("Invalid object payload was accepted: " + body);
  }
});

Deno.test("rejects payload above 256 KiB without content-length", async () => {
  const result = await readJsonObject(makeRequest('{"value":"' + "x".repeat(262145) + '"}'));
  if (result !== null) throw new Error("Oversized body was accepted");
});

Deno.test("rejects declared oversized body before parsing", async () => {
  const result = await readJsonObject(makeRequest("{}", {"content-length":"262145"}));
  if (result !== null) throw new Error("Oversized content-length was accepted");
});

Deno.test("accepts a body exactly at the byte ceiling", async () => {
  const padding = "x".repeat(262144 - 12);
  const body = '{"v":"' + padding + '"}';
  if (new TextEncoder().encode(body).byteLength !== 262144) {
    throw new Error("Test payload is not exactly 256 KiB");
  }
  const result = await readJsonObject(makeRequest(body));
  if (!result || result.v !== padding) throw new Error("Maximum-sized valid body was rejected");
});
