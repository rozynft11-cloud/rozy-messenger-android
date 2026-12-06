import { readBatchSize } from "./request-batch.ts";

const makeRequest = (body?: string, headers?: HeadersInit) =>
  new Request("https://rozygram.test/worker", {
    method: "POST",
    headers,
    ...(body === undefined ? {} : { body }),
  });

Deno.test("empty worker body uses the safe default", async () => {
  const result = await readBatchSize(makeRequest(), 25, 1, 100);
  if (result !== 25) throw new Error("Default batch size was not applied");
});

Deno.test("valid integer batch size is accepted", async () => {
  const result = await readBatchSize(makeRequest('{"batch_size":7}'), 25, 1, 100);
  if (result !== 7) throw new Error("Valid batch size was rejected");
});

Deno.test("missing batch_size uses default for a valid object", async () => {
  const result = await readBatchSize(makeRequest('{"source":"cron"}'), 25, 1, 100);
  if (result !== 25) throw new Error("Default batch size was not applied");
});

Deno.test("arrays, primitives, and malformed JSON are rejected", async () => {
  for (const body of ["[]", "null", "true", "{"]) {
    const result = await readBatchSize(makeRequest(body), 25, 1, 100);
    if (result !== null) throw new Error("Invalid JSON payload was accepted: " + body);
  }
});

Deno.test("string, decimal, and out-of-range batch sizes are rejected", async () => {
  for (const size of ['"5"', "1.5", "0", "101", "-1"]) {
    const result = await readBatchSize(makeRequest('{"batch_size":' + size + '}'), 25, 1, 100);
    if (result !== null) throw new Error("Invalid batch size was accepted: " + size);
  }
});

Deno.test("payload above 4 KiB is rejected without a content-length header", async () => {
  const result = await readBatchSize(makeRequest('{"note":"' + "x".repeat(5000) + '"}'), 25, 1, 100);
  if (result !== null) throw new Error("Oversized worker request body was accepted");
});

Deno.test("declared oversized payload is rejected early", async () => {
  const result = await readBatchSize(makeRequest("{}", {"content-length":"4097"}), 25, 1, 100);
  if (result !== null) throw new Error("Oversized content-length was accepted");
});
