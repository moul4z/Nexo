// Pluggy tells when a bank was read again. The request proves it came from
// Pluggy by its signature (HMAC-SHA256 of "t.body" with the secret of the
// webhook); without it nothing runs. The event only says which connection to
// read: no amount or text of the body is used.

/// `t=<unix seconds>,v1=<hex>` (more than one v1 while a secret is rotated).
export async function validSignature(header: string | null, body: string, secret: string,
  now = Date.now(), toleranceSeconds = 300): Promise<boolean> {
  if (!header || !secret) return false;
  const parts = header.split(",").map((p) => p.trim().split("="));
  const t = parts.find(([k]) => k === "t")?.[1] ?? "";
  if (!/^\d{1,12}$/.test(t) || Math.abs(now / 1000 - Number(t)) > toleranceSeconds) return false;
  const bytes = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", bytes.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const signed = bytes.encode(`${t}.${body}`);
  for (const [k, v] of parts) {
    if (k !== "v1" || !/^[0-9a-f]{64}$/i.test(v ?? "")) continue;
    const given = Uint8Array.from(v.match(/../g)!, (h) => parseInt(h, 16));
    // subtle.verify compares in constant time.
    if (await crypto.subtle.verify("HMAC", key, given, signed)) return true;
  }
  return false;
}

/// The connection to read for an event, or null when it asks for nothing.
/// The same event twice is harmless: storing is idempotent and a connection
/// is not read again within minutes.
export function itemToRead(body: string): string | null {
  let event: { event?: unknown; itemId?: unknown; id?: unknown };
  try {
    event = JSON.parse(body);
  } catch {
    return null;
  }
  if (!event || typeof event !== "object" || typeof event.event !== "string") return null;
  if (!/^(item\/(created|updated|error)|transactions\/(created|updated|deleted))$/.test(event.event)) return null;
  const id = event.itemId ?? (event.event.startsWith("item/") ? event.id : null);
  return typeof id === "string" && /^[0-9A-Za-z-]{1,64}$/.test(id) ? id : null;
}
