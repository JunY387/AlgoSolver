/* eslint-disable @typescript-eslint/no-require-imports -- Offline Worker integration tests. */
const test = require("node:test");
const assert = require("node:assert/strict");
const { randomBytes, createHash } = require("node:crypto");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { Miniflare } = require("miniflare");
const { buildSync } = require("esbuild");
/* eslint-enable @typescript-eslint/no-require-imports */

// Exercise the real route, D1 API and migration in a disposable Worker. Never
// connect to a running Relay instance or use a developer's persisted database.
const root = resolve(__dirname, "..");
const hex = length => randomBytes(length).toString("hex");
const proof = hex(32);
const local = "http://127.0.0.1:5173";
const remote = "https://relay.example.test";
function vault() {
  return { revision: 0, salt: hex(16), iv: hex(12), ciphertext: randomBytes(64).toString("base64") };
}

async function service(t, { dev = true, setup } = {}) {
  const bundle = buildSync({
    stdin: {
      contents: 'import * as route from "./app/api/relay-background/route.ts";' +
        'export default { fetch(request) { return route[request.method](request); } }',
      resolveDir: root,
    },
    external: ["cloudflare:workers", "node:*"], platform: "neutral",
    define: { "import.meta.env.DEV": String(dev) }, bundle: true, write: false, format: "esm",
  });
  const mf = new Miniflare({
    modules: true, script: bundle.outputFiles[0].text, d1Databases: ["DB"],
    compatibilityDate: "2026-05-15", compatibilityFlags: ["nodejs_compat"],
    bindings: setup === undefined ? {} : { RELAY_VAULT_SETUP: setup },
  });
  t.after(() => mf.dispose());
  const db = await mf.getD1Database("DB");
  const sql = readFileSync(resolve(root, "drizzle/0002_relay_background.sql"), "utf8");
  for (const statement of sql.split("--> statement-breakpoint")) await db.prepare(statement.trim()).run();

  async function send(method, body, { token = proof, key, host = dev ? local : remote, headers } = {}) {
    const response = await mf.dispatchFetch(host + "/api/relay-background", {
      method, body: body == null ? undefined : JSON.stringify(body),
      headers: {
        Origin: host, "Sec-Fetch-Site": "same-origin", "Content-Type": "application/json",
        ...(token && method !== "GET" ? { Authorization: "Bearer " + token } : {}),
        ...(key ? { "X-Relay-Setup": key } : {}), ...headers,
      },
    });
    assert.equal(response.headers.get("cache-control"), "no-store");
    const data = await response.json();
    if (!response.ok) assert.deepEqual(Object.keys(data), ["error"]);
    return { status: response.status, data };
  }
  return { db, send };
}

test("production is closed until an owner configures a strong setup secret", async t => {
  const { send } = await service(t, { dev: false });
  const data = vault();
  assert.deepEqual((await send("GET")).data, { exists: false, setupRequired: true, setupEnabled: false });
  assert.equal((await send("PUT", data)).status, 403);
  assert.equal((await send("PUT", data, { host: local })).status, 403);
  const weak = await service(t, { dev: false, setup: "123" });
  assert.equal((await weak.send("PUT", data, { key: "123" })).status, 403);
});

test("owner-only creation, no plaintext credentials, read/update/delete require the original proof", async t => {
  const key = hex(32);
  const { db, send } = await service(t, { dev: false, setup: key });
  const data = vault();
  const wrong = { token: hex(32) };
  assert.deepEqual((await send("GET")).data, { exists: false, setupRequired: true, setupEnabled: true });
  assert.equal((await send("PUT", data, { key: hex(32) })).status, 403);
  assert.equal((await send("PUT", data, { token: "", key })).status, 401);
  assert.deepEqual(await send("PUT", data, { key }), { status: 200, data: { revision: 1 } });
  const stored = await db.prepare("SELECT * FROM relay_background").first();
  assert.equal(stored.owner_hash, createHash("sha256").update(proof).digest("hex"));
  assert.ok(!JSON.stringify(stored).includes(key));
  const metadata = await send("GET");
  assert.deepEqual(metadata.data, { exists: true, setupRequired: false, salt: data.salt, revision: 1 });
  assert.equal((await send("POST", null, wrong)).status, 401);
  assert.equal((await send("POST", null, { token: "" })).status, 401);
  assert.deepEqual((await send("POST")).data, { ...data, revision: 1 });
  const next = { ...vault(), revision: 1, salt: data.salt };
  assert.equal((await send("PUT", next, { ...wrong, key })).status, 401);
  assert.equal((await send("DELETE", { revision: 1 }, wrong)).status, 401);
  assert.equal((await send("PUT", { ...next, salt: hex(16) })).status, 409);
  assert.equal((await send("PUT", { ...next, iv: data.iv })).status, 409);
  assert.deepEqual((await send("PUT", next)).data, { revision: 2 });
  assert.equal((await send("DELETE", { revision: 1 })).status, 409);
  assert.deepEqual((await send("POST")).data, { ...next, revision: 2 });
  assert.deepEqual((await send("DELETE", { revision: 2 })).data, { ok: true });
  assert.equal((await send("POST")).status, 401);
  assert.equal(await db.prepare("SELECT COUNT(*) AS n FROM relay_background_chunks").first("n"), 0);
  assert.equal((await send("PUT", data)).status, 403);
});

test("cross-origin requests, plaintext fields and malformed ciphertext are rejected", async t => {
  const { send } = await service(t);
  const data = vault();
  assert.equal((await send("PUT", data, { host: remote })).status, 403);
  assert.equal((await send("PUT", data, { headers: { Origin: remote } })).status, 403);
  assert.equal((await send("GET", null, { headers: { "Sec-Fetch-Site": "cross-site" } })).status, 403);
  for (const invalid of [
    { resume: "private" }, { revision: -1 }, { salt: "" }, { iv: hex(16) },
    { ciphertext: "no" }, { ciphertext: "A".repeat(24) + "====" }, { ciphertext: "!".repeat(24) },
  ]) {
    assert.equal((await send("PUT", { ...data, ...invalid })).status, 400);
  }
  assert.equal((await send("PUT", data, { headers: { "Content-Type": "text/plain" } })).status, 400);
  assert.deepEqual((await send("GET")).data, { exists: false, setupRequired: false, setupEnabled: true });
});

test("10 MiB ciphertext round-trips, oversized writes fail, competing edits cannot mix chunks", async t => {
  const { db, send } = await service(t);
  const data = { ...vault(), ciphertext: "a".repeat(10 * 1024 * 1024) };
  assert.equal((await send("PUT", { ...data, ciphertext: data.ciphertext + "aaaa" })).status, 400);
  assert.equal((await send("PUT", data)).status, 200);
  assert.equal(await db.prepare("SELECT COUNT(*) AS n FROM relay_background_chunks").first("n"), 10);
  const loaded = await send("POST");
  assert.equal(loaded.status, 200);
  assert.ok(loaded.data.ciphertext === data.ciphertext);
  const edits = ["A", "B"].map(c => ({
    ...data, iv: hex(12), revision: 1, ciphertext: c.repeat(1024 * 1024 + 4),
  }));
  const results = await Promise.all(edits.map(edit => send("PUT", edit)));
  assert.deepEqual(results.map(result => result.status).sort(), [200, 409]);
  const saved = (await send("POST")).data;
  const winner = edits[results.findIndex(result => result.status === 200)];
  assert.equal(saved.revision, 2);
  assert.equal(saved.iv, winner.iv);
  assert.ok(saved.ciphertext === winner.ciphertext);
  assert.equal(await db.prepare("SELECT COUNT(*) AS n FROM relay_background_chunks").first("n"), 2);
});
