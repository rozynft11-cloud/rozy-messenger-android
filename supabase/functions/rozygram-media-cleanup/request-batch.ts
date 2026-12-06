export async function readBatchSize(
  req: Request,
  defaultSize: number,
  minSize: number,
  maxSize: number,
): Promise<number | null> {
  const maxBytes = 4096;
  const declaredLength = Number(req.headers.get("content-length") || "0");
  if (Number.isFinite(declaredLength) && declaredLength > maxBytes) return null;
  if (!req.body) return defaultSize;

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
    if (total === 0) return defaultSize;
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const body = JSON.parse(new TextDecoder().decode(bytes));
    if (!body || typeof body !== "object" || Array.isArray(body)) return null;
    if (body.batch_size === undefined) return defaultSize;
    if (typeof body.batch_size !== "number" ||
        !Number.isInteger(body.batch_size) ||
        body.batch_size < minSize ||
        body.batch_size > maxSize) return null;
    return body.batch_size;
  } catch {
    try { await reader.cancel(); } catch { /* stream already closed */ }
    return null;
  }
}
