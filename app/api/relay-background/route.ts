import { env } from "cloudflare:workers";
import { timingSafeEqual } from "node:crypto";
import { z } from "zod";

// The client derives a separate access proof and encryption key. Only the proof
// is sent here. D1 holds its hash, public encryption parameters and ciphertext.
const chunkSize = 1024 * 1024;
const maxCiphertext = 10 * chunkSize;
const setupFormat = /^[!-~]{32,256}$/;
const revision = z.number().int().min(0).max(Number.MAX_SAFE_INTEGER - 1);
const removal = z.object({ revision: revision.positive() }).strict();
const envelope = z.object({
  revision,
  salt: z.string().regex(/^[a-f0-9]{32}$/),
  iv: z.string().regex(/^[a-f0-9]{24}$/),
  ciphertext: z.string().min(24).max(maxCiphertext).refine(value => {
    const end = value.endsWith("==") ? -2 : value.endsWith("=") ? -1 : value.length;
    return value.length % 4 === 0 && !/[^A-Za-z0-9+/]/.test(value.slice(0, end));
  }),
}).strict();

function json(value: unknown, status = 200) {
  return Response.json(value, { status, headers: { "Cache-Control": "no-store" } });
}

function error(status: number, message: string) {
  return json({ error: message }, status);
}

const unauthorized = () => error(401, "背景库密码不正确，或背景库已被删除。");
const conflict = () => error(409, "背景库已在其他窗口更改，请重新解锁后再试。");
const unavailable = () => error(503, "背景库服务暂时不可用，请稍后重试。");

async function digest(value: string) {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
}

async function readBody(request: Request, maxBytes: number): Promise<unknown> {
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json" ||
      Number(request.headers.get("content-length")) > maxBytes) return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  const decoder = new TextDecoder("utf-8", { fatal: true });
  const parts: string[] = [];
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      maxBytes -= value.byteLength;
      if (maxBytes < 0) {
        void reader.cancel().catch(() => {});
        return null;
      }
      parts.push(decoder.decode(value, { stream: true }));
    }
    return JSON.parse(parts.join("") + decoder.decode());
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}

async function load(db: D1Database, hash: string) {
  // Read in one statement so metadata and chunks always refer to one revision.
  const { results } = await db.prepare(`
    SELECT v.salt, v.iv, v.revision, c.ciphertext
    FROM relay_background v JOIN relay_background_chunks c ON c.vault_id = v.id
    WHERE v.id = 1 AND v.owner_hash = ? ORDER BY c.position
  `).bind(hash).all<z.infer<typeof envelope>>();
  if (!results.length) return unauthorized();
  const { salt, iv, revision } = results[0];
  return json({ salt, iv, revision, ciphertext: results.map(part => part.ciphertext).join("") });
}

async function save(db: D1Database, hash: string, data: z.infer<typeof envelope>) {
  const { salt, iv, revision, ciphertext } = data;
  // D1 limits each row to 2 MB. Claim the revision, replace all chunks and
  // commit in one batch. A competing writer whose claim fails must also skip
  // the DELETE and every INSERT, even if both started with the same revision.
  const writeId = crypto.randomUUID();
  const claim = revision === 0
    ? db.prepare(`INSERT INTO relay_background (id, owner_hash, salt, iv, revision, write_id)
        VALUES (1, ?, ?, ?, 1, ?) ON CONFLICT(id) DO NOTHING`).bind(hash, salt, iv, writeId)
    : db.prepare(`UPDATE relay_background SET revision = revision + 1, iv = ?, write_id = ?
        WHERE id = 1 AND owner_hash = ? AND salt = ? AND revision = ? AND iv <> ?`)
      .bind(iv, writeId, hash, salt, revision, iv);
  const clear = db.prepare(`DELETE FROM relay_background_chunks WHERE vault_id = 1
    AND EXISTS (SELECT 1 FROM relay_background WHERE id = 1 AND write_id = ?)`).bind(writeId);
  const insert = db.prepare(`INSERT INTO relay_background_chunks (vault_id, position, ciphertext)
    SELECT id, ?, ? FROM relay_background WHERE id = 1 AND write_id = ?`);
  const batch = [claim, clear];
  for (let i = 0; i < ciphertext.length; i += chunkSize) {
    batch.push(insert.bind(i / chunkSize, ciphertext.slice(i, i + chunkSize), writeId));
  }
  const [result] = await db.batch(batch);
  return result.meta.changes === 1 ? json({ revision: revision + 1 }) : conflict();
}

async function handle(request: Request) {
  const url = new URL(request.url);
  const site = request.headers.get("sec-fetch-site");
  const origin = request.headers.get("origin");
  if ((site && site !== "same-origin") || (origin && origin !== url.origin)) {
    return error(403, "请在当前 Relay 页面访问背景库。");
  }
  const { DB: db, RELAY_VAULT_SETUP: setup } = env as Cloudflare.Env & { RELAY_VAULT_SETUP?: string };
  if (!db) return unavailable();
  const local = import.meta.env.DEV && url.protocol === "http:" &&
    (url.hostname === "127.0.0.1" || url.hostname === "localhost");

  try {
    if (request.method === "GET") {
      const info = await db.prepare("SELECT salt, revision FROM relay_background WHERE id = 1").first();
      return info ? json({ exists: true, setupRequired: false, ...info })
        : json({ exists: false, setupRequired: !local, setupEnabled: local || setupFormat.test(setup ?? "") });
    }

    const proof = /^Bearer ([a-f0-9]{64})$/.exec(request.headers.get("authorization") ?? "")?.[1];
    if (!proof) return unauthorized();
    const hash = Array.from(await digest(proof), b => b.toString(16).padStart(2, "0")).join("");
    if (request.method === "POST") return await load(db, hash);

    if (request.method === "DELETE") {
      const body = removal.safeParse(await readBody(request, 256));
      if (!body.success) return error(400, "背景库版本号无效。");
      const result = await db.prepare("DELETE FROM relay_background WHERE id = 1 AND owner_hash = ? AND revision = ?")
        .bind(hash, body.data.revision).run();
      if (result.meta.changes) return json({ ok: true });
      const owner = await db.prepare("SELECT id FROM relay_background WHERE id = 1 AND owner_hash = ?").bind(hash).first();
      return owner ? conflict() : unauthorized();
    }

    if (request.method !== "PUT") return error(405, "不支持此操作。");
    // Authorize before accepting a potentially large encrypted document. The
    // conditional write in save() rechecks ownership and version atomically.
    const current = await db.prepare("SELECT owner_hash = ? AS owner FROM relay_background WHERE id = 1")
      .bind(hash).first<{ owner: number }>();
    if (current && !current.owner) return unauthorized();
    if (!current && !local) {
      const supplied = request.headers.get("x-relay-setup") ?? "";
      if (!setup || !setupFormat.test(setup) || !setupFormat.test(supplied) ||
          !timingSafeEqual(await digest(setup), await digest(supplied))) {
        return error(403, "仅背景库所有者可以创建，请检查初始化密钥。");
      }
    }
    const body = envelope.safeParse(await readBody(request, maxCiphertext + 1024));
    if (!body.success) return error(400, "背景库加密数据格式或大小无效。");
    if (current ? body.data.revision === 0 : body.data.revision !== 0) return conflict();
    return await save(db, hash, body.data);
  } catch {
    // A binding failure must never expose request contents, credentials or SQL.
    return unavailable();
  }
}

export function GET(request: Request) { return handle(request); }
export function POST(request: Request) { return handle(request); }
export function PUT(request: Request) { return handle(request); }
export function DELETE(request: Request) { return handle(request); }
