import { env } from "cloudflare:workers";
import { createHash, randomBytes, randomInt } from "node:crypto";
import { z } from "zod";

const lifetime = 5 * 60_000;
const maxBody = 96 * 1024;
const localDisplays = new Set(["http://127.0.0.1:5173", "http://localhost:5173"]);
const code = z.string().regex(/^\d{6}$/);
const token = z.string().regex(/^[0-9a-f]{64}$/);
const sdp = z.string().max(64 * 1024).regex(/^v=0\r?\n/).regex(/^m=application /m);
const message = z.discriminatedUnion("action", [
  z.object({ action: z.literal("create"), offer: sdp }).strict(),
  z.object({ action: z.literal("join"), code }).strict(),
  z.object({ action: z.literal("answer"), code, token, answer: sdp }).strict(),
  z.object({ action: z.literal("poll"), code, token }).strict(),
  z.object({ action: z.literal("close"), code, token }).strict(),
]);

function responseHeaders(request: Request) {
  const headers = new Headers({ "Cache-Control": "no-store", Vary: "Origin" });
  const origin = request.headers.get("origin");
  if (origin && origin !== new URL(request.url).origin) {
    if (!localDisplays.has(origin)) return null;
    headers.set("Access-Control-Allow-Origin", origin);
  } else if (!origin && ["cross-site", "same-site"].includes(request.headers.get("sec-fetch-site") ?? "")) {
    return null;
  }
  return headers;
}

function forbidden() {
  return Response.json({ error: "请在 Relay 页面配对。" }, {
    status: 403, headers: { "Cache-Control": "no-store", Vary: "Origin" },
  });
}

export function OPTIONS(request: Request) {
  const headers = responseHeaders(request);
  if (!headers) return forbidden();
  headers.set("Access-Control-Allow-Methods", "POST");
  headers.set("Access-Control-Allow-Headers", "Content-Type");
  headers.set("Access-Control-Max-Age", "600");
  return new Response(null, { status: 204, headers });
}

async function readMessage(request: Request): Promise<unknown> {
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json" ||
      Number(request.headers.get("content-length")) > maxBody) return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  let bytes = 0;
  let body = "";
  const decoder = new TextDecoder("utf-8", { fatal: true });
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxBody) {
        void reader.cancel().catch(() => {});
        return null;
      }
      body += decoder.decode(value, { stream: true });
    }
    return JSON.parse(body + decoder.decode());
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}

const hash = (value: string) => createHash("sha256").update(value).digest("hex");

// Enforce a shared per-IP limit across Worker instances. Only the two public
// actions spend attempts. A busy display polling its own room cannot lock it out.
async function allowAttempt(db: D1Database, request: Request, action: "create" | "join", now: number) {
  const bucket = hash(action + "/" + (request.headers.get("cf-connecting-ip") ?? "local"));
  const [, , result] = await db.batch([
    db.prepare("DELETE FROM relay_pairs WHERE expires_at <= ?").bind(now),
    db.prepare("DELETE FROM relay_pair_attempts WHERE expires_at <= ?").bind(now),
    db.prepare(`INSERT INTO relay_pair_attempts (bucket, attempts, expires_at) VALUES (?, 1, ?)
      ON CONFLICT(bucket) DO UPDATE SET attempts = attempts + 1 WHERE attempts < 12`).bind(bucket, now + 60_000),
  ]);
  return result.meta.changes === 1;
}

export async function POST(request: Request) {
  const headers = responseHeaders(request);
  if (!headers) return forbidden();
  const json = (data: unknown, status = 200) => Response.json(data, { status, headers });
  const expired = () => json({ error: "配对已失效，请在展示端重新生成配对码。" }, 410);
  const unavailable = () => json({ error: "配对服务暂时不可用，请稍后重试。" }, 503);
  const input = message.safeParse(await readMessage(request));
  if (!input.success) return json({ error: "配对请求格式不正确。" }, 400);
  const data = input.data;
  const db = env.DB;
  const now = Date.now();
  if (!db) return unavailable();
  try {
    if (data.action === "create" || data.action === "join") {
      if (!await allowAttempt(db, request, data.action, now)) {
        return json({ error: "配对尝试过于频繁，请一分钟后再试。" }, 429);
      }
      const secret = randomBytes(32).toString("hex");
      const proof = hash(secret);
      if (data.action === "join") {
        // The claim and read must be atomic, including across concurrent joins.
        const room = await db.prepare(`UPDATE relay_pairs SET capture_hash = ?
          WHERE code = ? AND capture_hash IS NULL AND expires_at > ? RETURNING offer`)
          .bind(proof, data.code, now).first<{ offer: string }>();
        return room ? json({ offer: room.offer, token: secret })
          : json({ error: "配对码无效、已使用或已过期。" }, 404);
      }
      const expiresAt = now + lifetime;
      for (let attempt = 0; attempt < 5; attempt++) {
        const pin = randomInt(1_000_000).toString().padStart(6, "0");
        const room = await db.prepare(`INSERT INTO relay_pairs (code, display_hash, offer, expires_at)
          VALUES (?, ?, ?, ?) ON CONFLICT(code) DO NOTHING`).bind(pin, proof, data.offer, expiresAt).run();
        if (room.meta.changes === 1) return json({ code: pin, token: secret, expiresAt });
      }
      return unavailable();
    }

    const proof = hash(data.token);
    if (data.action === "poll") {
      const result = await db.prepare(`SELECT answer FROM relay_pairs
        WHERE code = ? AND display_hash = ? AND expires_at > ?`).bind(data.code, proof, now).first();
      return result ? json(result) : expired();
    }
    const result = data.action === "answer"
      ? await db.prepare(`UPDATE relay_pairs SET answer = ?, offer = NULL
          WHERE code = ? AND capture_hash = ? AND expires_at > ? AND (answer IS NULL OR answer = ?)`)
        .bind(data.answer, data.code, proof, now, data.answer).run()
      : await db.prepare(`DELETE FROM relay_pairs WHERE code = ? AND (display_hash = ? OR capture_hash = ?)`)
        .bind(data.code, proof, proof).run();
    return result.meta.changes === 1 ? json({ ok: true }) : expired();
  } catch {
    // No logging of tokens, network candidates, SDP or SQL errors.
    return unavailable();
  }
}
