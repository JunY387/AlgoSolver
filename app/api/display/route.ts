import { and, eq, gt, isNull, lt, lte, or, sql } from "drizzle-orm";
import { z } from "zod";
import { getDb } from "../../../db";
import { displayHistory, displaySessions } from "../../../db/schema";
import { answerHoldIdSchema, captureRequestSchema, displayScanStatusSchema, displaySnapshotSchema } from "../../display-snapshot";

const codeLifetime = 5 * 60_000;
const sessionLifetime = 4 * 60 * 60_000;
const maxRequestBytes = 640 * 1024;
const headers = { "Cache-Control": "no-store" };
const invalidCodeMessage = "配对码无效、已使用或已过期。请在扫描端生成新配对码。";
const expiredMessage = "展示连接已结束。请重新配对。";

const pairingAction = z.discriminatedUnion("action", [
  z.object({ action: z.literal("create") }),
  z.object({ action: z.literal("join"), code: z.string().regex(/^\d{6}$/) }),
]);
const displayState = z.object({
  revision: z.number().int().positive().max(Number.MAX_SAFE_INTEGER),
  snapshot: displaySnapshotSchema.nullable(),
  scanStatus: displayScanStatusSchema.optional(),
  scannerNow: z.number().int().positive().max(Number.MAX_SAFE_INTEGER).optional(),
}).strict();

function json(value: unknown, status = 200) {
  return Response.json(value, { status, headers });
}

function error(message: string, status: number) {
  return json({ error: message }, status);
}

async function handle(request: Request, action: () => Promise<Response>) {
  const site = request.headers.get("sec-fetch-site");
  const origin = request.headers.get("origin");
  if (site === "cross-site" || site === "same-site" ||
      (site !== "same-origin" && origin && origin !== new URL(request.url).origin)) {
    return error("请在算法题助手内使用展示连接。", 403);
  }

  try {
    return await action();
  } catch {
    console.warn("Display synchronization failed", { method: request.method });
    return error("展示连接服务暂时不可用，请稍后重试。", 503);
  }
}

async function readBody(request: Request): Promise<unknown> {
  if (request.headers.get("content-type")?.split(";", 1)[0].trim() !== "application/json") return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let bytes = 0;
  let text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxRequestBytes) {
        void reader.cancel().catch(() => {});
        return null;
      }
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}

function hex(bytes: Uint8Array) {
  return Array.from(bytes, value => value.toString(16).padStart(2, "0")).join("");
}

function makeToken() {
  return hex(crypto.getRandomValues(new Uint8Array(32)));
}

async function tokenHash(token: string) {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token))));
}

function hashFromRequest(request: Request) {
  const token = /^Bearer ([a-f0-9]{64})$/.exec(request.headers.get("authorization") ?? "")?.[1];
  return token ? tokenHash(token) : null;
}

export function POST(request: Request) {
  return handle(request, async () => {
    const parsed = pairingAction.safeParse(await readBody(request));
    if (!parsed.success) return error("请输入六位配对码。", 400);
    const now = Date.now();
    const db = getDb();
    const token = makeToken();
    const hash = await tokenHash(token);

    if (parsed.data.action === "join") {
      // A single update claims the code, so simultaneous viewers cannot both join.
      const [claimed] = await db.update(displaySessions).set({ viewerHash: hash }).where(and(
        eq(displaySessions.pairCode, parsed.data.code),
        gt(displaySessions.codeExpiresAt, now),
        gt(displaySessions.expiresAt, now),
        isNull(displaySessions.viewerHash),
      )).returning({ viewerHash: displaySessions.viewerHash });
      return claimed ? json({ token }) : error(invalidCodeMessage, 404);
    }

    await db.delete(displaySessions).where(lte(displaySessions.expiresAt, now));
    const codeExpiresAt = now + codeLifetime;
    for (let attempt = 0; attempt < 5; attempt++) {
      const random = crypto.getRandomValues(new Uint32Array(1))[0];
      const code = (random % 1_000_000).toString().padStart(6, "0");
      const [created] = await db.insert(displaySessions).values({
        writerHash: hash, pairCode: code, codeExpiresAt, expiresAt: now + sessionLifetime,
      }).onConflictDoNothing().returning({ code: displaySessions.pairCode });
      if (created) return json({ token, code, codeExpiresAt }, 201);
    }
    return error("暂时无法生成配对码，请重试。", 503);
  });
}

export function GET(request: Request) {
  return handle(request, async () => {
    const hash = await hashFromRequest(request);
    if (!hash) return error(expiredMessage, 401);
    const activeRoom = and(gt(displaySessions.expiresAt, Date.now()),
      or(eq(displaySessions.writerHash, hash), eq(displaySessions.viewerHash, hash)));
    const db = getDb();
    const after = new URL(request.url).searchParams.get("historyAfter");
    if (after !== null) {
      const revision = Number(after);
      if (!/^\d{1,16}$/.test(after) || !Number.isSafeInteger(revision)) return error("历史记录页码无效。", 400);
      const room = await db.select({ id: displaySessions.writerHash }).from(displaySessions).where(activeRoom).get();
      if (!room) return error(expiredMessage, 410);
      // Stored records can contain camera photos. Bound each response while allowing
      // viewers to fetch every question, including updates missed between polls.
      const pageSize = 4;
      const rows = await db.select({ revision: displayHistory.revision, snapshot: displayHistory.snapshot })
        .from(displayHistory).where(and(eq(displayHistory.writerHash, room.id), gt(displayHistory.revision, revision)))
        .orderBy(displayHistory.revision).limit(pageSize + 1);
      return json({ items: rows.slice(0, pageSize).map(row => ({ revision: row.revision, snapshot: JSON.parse(row.snapshot) })),
        hasMore: rows.length > pageSize });
    }
    const room = await db.select({
      viewerHash: displaySessions.viewerHash, revision: displaySessions.revision, snapshot: displaySessions.snapshot,
    }).from(displaySessions).where(activeRoom).get();
    if (!room) return error(expiredMessage, 410);
    const stored = room.snapshot ? JSON.parse(room.snapshot) : null;
    const content = stored && "snapshot" in stored ? stored : { snapshot: stored };
    // A viewer command and the pairing handshake can change without a writer revision.
    const command = content.captureRequest;
    // A camera click must not photograph a different page after a disconnect.
    if (command?.issuedAt) {
      if (Date.now() - command.issuedAt > 8_000) command.expired = true;
      delete command.issuedAt;
    }
    const tag = '"' + [room.revision, room.viewerHash ? 1 : 0, content.resumeRequest,
      command?.id, command?.action, command?.scanId, command?.expired].join(":") + '"';
    const pollHeaders = { ...headers, ETag: tag };
    if (request.headers.get("if-none-match") === tag) return new Response(null, { status: 304, headers: pollHeaders });
    return Response.json({ paired: !!room.viewerHash, revision: room.revision, ...content, serverNow: Date.now() }, { headers: pollHeaders });
  });
}

export function PUT(request: Request) {
  return handle(request, async () => {
    const hash = await hashFromRequest(request);
    if (!hash) return error(expiredMessage, 401);
    const parsed = displayState.safeParse(await readBody(request));
    if (!parsed.success) return error("题目内容无法同步。", 400);
    const { revision, snapshot, scanStatus, scannerNow } = parsed.data;
    const now = Date.now();
    const db = getDb();
    const activeWriter = and(eq(displaySessions.writerHash, hash), gt(displaySessions.expiresAt, now));
    const scannerClockOffset = scannerNow === undefined ? undefined : scannerNow - now;
    const payload = scanStatus ? JSON.stringify({ snapshot, scanStatus, scannerClockOffset }) : snapshot ? JSON.stringify(snapshot) : null;
    const holdId = scanStatus?.hold?.id;
    const captureId = scanStatus?.captureControl?.id;
    const scanId = scanStatus?.captureControl?.scanId ?? null;
    // Retain an unconsumed viewer action only while its phase is still current.
    const retainedPhaseAction = holdId ? sql<string>`CASE WHEN json_extract(${displaySessions.snapshot}, '$.resumeRequest') = ${holdId}
      THEN json_set(${payload}, '$.resumeRequest', ${holdId})
      WHEN json_extract(${displaySessions.snapshot}, '$.captureRequest.action') = 'append_code'
        AND json_extract(${displaySessions.snapshot}, '$.captureRequest.id') = ${holdId}
      THEN json_set(${payload}, '$.captureRequest', json_extract(${displaySessions.snapshot}, '$.captureRequest'))
      ELSE ${payload} END`
      : captureId ? sql<string>`CASE WHEN json_extract(${displaySessions.snapshot}, '$.captureRequest.id') = ${captureId}
        AND (json_extract(${displaySessions.snapshot}, '$.captureRequest.scanId') IS NULL
          OR json_extract(${displaySessions.snapshot}, '$.captureRequest.scanId') = ${scanId})
        THEN json_set(${payload}, '$.captureRequest', json_extract(${displaySessions.snapshot}, '$.captureRequest'))
        ELSE ${payload} END` : payload;
    // A requested switch survives reads and phase changes for this question alone.
    const nextQuestionId = scanStatus?.nextQuestionId;
    const stored = nextQuestionId && snapshot?.historyId === nextQuestionId ? sql<string>`CASE
      WHEN json_extract(${displaySessions.snapshot}, '$.captureRequest.action') = 'next_question'
        AND json_extract(${displaySessions.snapshot}, '$.captureRequest.id') = ${nextQuestionId}
      THEN json_set(${payload}, '$.captureRequest', json_extract(${displaySessions.snapshot}, '$.captureRequest'))
      ELSE ${retainedPhaseAction} END` : retainedPhaseAction;
    // A slow previous send must not replace a newer question or a completed answer.
    const [updated] = await db.update(displaySessions).set({ revision, snapshot: stored }).where(and(activeWriter, lt(displaySessions.revision, revision))).returning({ revision: displaySessions.revision });
    if (updated) return json({ ok: true });
    const room = await db.select({ revision: displaySessions.revision }).from(displaySessions).where(activeWriter).get();
    return room ? json({ ok: true }) : error(expiredMessage, 410);
  });
}

export function PATCH(request: Request) {
  return handle(request, async () => {
    const hash = await hashFromRequest(request);
    if (!hash) return error(expiredMessage, 401);
    const parsed = z.union([z.object({ action: z.literal("resume"), holdId: answerHoldIdSchema }).strict(),
      captureRequestSchema]).safeParse(await readBody(request));
    if (!parsed.success) return error("无法识别这项扫描操作。", 400);
    const command = parsed.data;
    const pendingAction = sql<string>`json_extract(${displaySessions.snapshot}, '$.captureRequest.action')`;
    const control = sql`json_extract(${displaySessions.snapshot}, '$.scanStatus.captureControl')`;
    const sameTarget = sql`json_extract(${control}, '$.target') =
      ${command.action === "finish_statement" || command.action === "scan_statement" ? "statement" : "editor"}`;
    const enabled = sql`coalesce(json_extract(${control}, '$.canAdvance'), 1) = 1`;
    const validAction = "scanId" in command
      ? sql`json_extract(${control}, '$.scanId') = ${command.scanId}
        AND (json_type(${control}, '$.autoContinue') IS NOT NULL OR ${command.action === "scan_statement" || command.action === "scan_editor" ? sameTarget : sql`0`})
        AND ${command.action === "scan_editor" || command.action === "toggle_auto"
          ? sql`coalesce(json_extract(${control}, '$.imagesOnly'), 0) = 0` : sql`1`}
        AND ${command.action === "scan_statement" ? sql`coalesce(json_extract(${control}, '$.readingCode'), 0) = 0`
          : command.action === "solve_current" ? enabled
          : command.action === "force_solve" ? sql`json_extract(${control}, '$.canForceSolve') = 1
            AND coalesce(json_extract(${control}, '$.busy'), 0) = 0
            AND coalesce(json_extract(${control}, '$.readingCode'), 0) = 0
            AND json_extract(${displaySessions.snapshot}, '$.snapshot.kind') = 'algorithm'
            AND json_extract(${displaySessions.snapshot}, '$.snapshot.phase') IN ('collecting', 'failed')`
          : command.action === "undo_frame" ? sql`json_extract(${control}, '$.canUndo') = 1`
          : command.action === "scan_editor" ? sql`coalesce(json_extract(${displaySessions.snapshot}, '$.snapshot.kind'), 'algorithm') = 'algorithm'`
          : sql`1`}`
      : sql`${sameTarget} AND ${enabled}`;
    const match = command.action === "resume"
      ? sql`json_extract(${displaySessions.snapshot}, '$.scanStatus.hold.id') = ${command.holdId}
        AND (${pendingAction} IS NULL OR ${pendingAction} <> 'next_question')`
      : command.action === "append_code"
      ? sql`json_extract(${displaySessions.snapshot}, '$.scanStatus.hold.id') = ${command.id}
        AND json_extract(${displaySessions.snapshot}, '$.snapshot.readingCode') = 1
        AND json_extract(${displaySessions.snapshot}, '$.snapshot.phase') = 'solved'
        AND json_extract(${displaySessions.snapshot}, '$.resumeRequest') IS NULL
        AND (${pendingAction} IS NULL OR ${pendingAction} = 'append_code')`
      : command.action === "next_question"
      ? sql`json_extract(${displaySessions.snapshot}, '$.scanStatus.nextQuestionId') = ${command.id}
        AND json_extract(${displaySessions.snapshot}, '$.snapshot.historyId') = ${command.id}`
      : sql`json_extract(${displaySessions.snapshot}, '$.scanStatus.captureControl.id') = ${command.id}
        AND ${validAction} AND (${pendingAction} IS NULL OR ${pendingAction} = ${command.action})`;
    const stamped = "scanId" in command ? { ...command, issuedAt: Date.now() } : command;
    const next = command.action === "resume"
      ? sql<string>`json_set(${displaySessions.snapshot}, '$.resumeRequest', ${command.holdId})`
      : command.action === "next_question"
      ? sql<string>`json_set(json_remove(${displaySessions.snapshot}, '$.resumeRequest'), '$.captureRequest', json(${JSON.stringify(command)}))`
      : sql<string>`CASE WHEN ${pendingAction} IS NULL
        THEN json_set(${displaySessions.snapshot}, '$.captureRequest', json(${JSON.stringify(stamped)}))
        ELSE ${displaySessions.snapshot} END`;
    const [updated] = await getDb().update(displaySessions).set({ snapshot: next }).where(and(
      eq(displaySessions.viewerHash, hash), gt(displaySessions.expiresAt, Date.now()), match,
    )).returning({ revision: displaySessions.revision });
    return updated ? json({ ok: true }) : error("扫描阶段已更新，请稍候。", 409);
  });
}

export function DELETE(request: Request) {
  return handle(request, async () => {
    const hash = await hashFromRequest(request);
    if (!hash) return error(expiredMessage, 401);
    await getDb().delete(displaySessions).where(or(eq(displaySessions.writerHash, hash), eq(displaySessions.viewerHash, hash)));
    return json({ ok: true });
  });
}
