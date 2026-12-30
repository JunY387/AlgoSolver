/* eslint-disable @typescript-eslint/no-require-imports -- Offline Worker integration tests. */
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { Miniflare } = require("miniflare");
const { buildSync } = require("esbuild");
/* eslint-enable @typescript-eslint/no-require-imports */

const root = resolve(__dirname, "..");
const host = "https://relay.example.test";
const offer = "v=0\r\ns=-\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=setup:actpass\r\n";
const answer = offer.replace("actpass", "active");
const create = { action: "create", offer };
const hash = value => createHash("sha256").update(value).digest("hex");
const bundle = buildSync({
  stdin: {
    contents: 'import * as route from "./app/api/relay-pair/route.ts";' +
      'export default { fetch(request) { return route[request.method](request); } }',
    resolveDir: root,
  },
  external: ["cloudflare:workers", "node:*"], platform: "neutral", bundle: true, write: false, format: "esm",
});

async function service(t) {
  const mf = new Miniflare({
    modules: true, script: bundle.outputFiles[0].text, d1Databases: ["DB"],
    compatibilityDate: "2026-05-15", compatibilityFlags: ["nodejs_compat"],
  });
  t.after(() => mf.dispose());
  const db = await mf.getD1Database("DB");
  const sql = readFileSync(resolve(root, "drizzle/0003_relay_pair.sql"), "utf8");
  for (const statement of sql.split("--> statement-breakpoint")) await db.prepare(statement.trim()).run();
  async function send(body, headers) {
    const response = await mf.dispatchFetch(host + "/api/relay-pair", {
      method: body ? "POST" : "OPTIONS", body: body ? JSON.stringify(body) : undefined,
      headers: { Origin: host, "Content-Type": "application/json", ...headers },
    });
    assert.equal(response.headers.get("cache-control"), "no-store");
    const data = response.status === 204 ? null : await response.json();
    if (!response.ok) assert.deepEqual(Object.keys(data), ["error"]);
    return { status: response.status, data, headers: response.headers };
  }
  return { db, send };
}

test("one capture wins the code, separate tokens control signaling and either side can close", async t => {
  const { db, send } = await service(t);
  const { data, status } = await send(create);
  assert.equal(status, 200);
  const { code, token, expiresAt } = data;
  assert.match(code, /^\d{6}$/);
  assert.match(token, /^[0-9a-f]{64}$/);
  assert.ok(Math.abs(expiresAt - Date.now() - 300_000) < 2000);

  const poll = { action: "poll", code, token };
  assert.deepEqual((await send(poll)).data, { answer: null });
  const claims = await Promise.all([send({ action: "join", code }), send({ action: "join", code })]);
  assert.deepEqual(claims.map(result => result.status).sort(), [200, 404]);
  const capture = claims.find(result => result.status === 200).data;
  assert.equal(capture.offer, offer);
  assert.match(capture.token, /^[0-9a-f]{64}$/);
  assert.notEqual(capture.token, token);
  const submit = { action: "answer", code, token: capture.token, answer };
  assert.equal((await send({ ...poll, token: capture.token })).status, 410);
  assert.equal((await send({ ...submit, token })).status, 410);
  assert.equal((await send({ ...poll, action: "close", token: "0".repeat(64) })).status, 410);
  assert.equal((await send(submit)).status, 200);
  assert.equal((await send(submit)).status, 200);
  assert.equal((await send({ ...submit, answer: offer })).status, 410);
  assert.deepEqual((await send(poll)).data, { answer });
  const row = await db.prepare("SELECT * FROM relay_pairs").first();
  assert.equal(row.offer, null);
  assert.equal(row.display_hash, hash(token));
  assert.equal(row.capture_hash, hash(capture.token));
  assert.equal((await send({ ...poll, action: "close", token: capture.token })).status, 200);
  assert.equal((await send(poll)).status, 410);
  assert.equal(await db.prepare("SELECT * FROM relay_pairs").first(), null);
  const second = (await send(create)).data;
  assert.equal((await send({ action: "close", code: second.code, token: second.token })).status, 200);
});

test("expired rooms cannot exchange SDP and stale rows are reclaimed", async t => {
  const { db, send } = await service(t);
  const { code, token } = (await send(create)).data;
  const capture = (await send({ action: "join", code })).data;
  const second = (await send(create)).data;
  await db.prepare("UPDATE relay_pairs SET expires_at = 0").run();
  assert.equal((await send({ action: "poll", code, token })).status, 410);
  assert.equal((await send({ action: "answer", code, token: capture.token, answer })).status, 410);
  assert.equal((await send({ action: "join", code: second.code })).status, 404);
  assert.equal(await db.prepare("SELECT * FROM relay_pairs").first(), null);
});

test("failed guesses are throttled by D1 without blocking display polls, then expire", async t => {
  const { db, send } = await service(t);
  const { code, token } = (await send(create)).data;
  const wrong = code === "000000" ? "123456" : "000000";
  for (let i = 0; i < 12; i++) {
    assert.equal((await send({ action: "join", code: wrong })).status, 404);
  }
  assert.equal((await send({ action: "join", code })).status, 429);
  assert.deepEqual((await send({ action: "poll", code, token })).data, { answer: null });
  await db.prepare("UPDATE relay_pair_attempts SET expires_at = 0").run();
  assert.equal((await send({ action: "join", code })).status, 200);
});

test("only local Relay origins or the same site may negotiate, media and unexpected fields are rejected", async t => {
  const { send } = await service(t);
  for (const Origin of ["http://127.0.0.1:5173", "http://localhost:5173"]) {
    const headers = { Origin, "Sec-Fetch-Site": "cross-site", "Access-Control-Request-Method": "POST" };
    const preflight = await send(null, headers);
    assert.equal(preflight.status, 204);
    assert.equal(preflight.headers.get("access-control-allow-methods"), "POST");
    assert.equal(preflight.headers.get("access-control-allow-origin"), Origin);
    const response = await send(create, headers);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("access-control-allow-origin"), Origin);
    assert.equal((await send({}, headers)).headers.get("access-control-allow-origin"), Origin);
  }
  for (const Origin of ["https://untrusted.test", "http://localhost:51730", "null"]) {
    assert.equal((await send(null, { Origin })).status, 403);
    assert.equal((await send(create, { Origin })).status, 403);
  }
  for (const invalid of [
    { action: "join", code: 123456 }, { action: "join", code: "12" },
    { ...create, photo: "..." }, { ...create, offer: "image/jpeg" }, { ...create, offer: offer + "a".repeat(100000) },
    { action: "poll", token: "invalid", code: "222222" }, { action: "close", code: "222222" },
  ]) assert.equal((await send(invalid)).status, 400);
  assert.equal((await send(create, { "Content-Type": "text/plain" })).status, 400);
});
