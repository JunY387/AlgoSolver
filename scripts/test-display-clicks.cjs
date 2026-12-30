/* eslint-disable @typescript-eslint/no-require-imports -- Standalone offline Node test. */
const assert = require("node:assert/strict");
const { randomUUID } = require("node:crypto");
const { readFileSync, readdirSync } = require("node:fs");
const { createRequire } = require("node:module");
const { dirname, resolve } = require("node:path");
const { DatabaseSync } = require("node:sqlite");
const test = require("node:test");
const { drizzle } = require("drizzle-orm/sqlite-proxy");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Load the real route and schemas, replacing only the Workers DB binding and the clock.
function loadRoute(db, clock) {
  function load(file) {
    const requireDependency = createRequire(file);
    const { outputText } = ts.transpileModule(readFileSync(file, "utf8"), {
      fileName: file,
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
    });
    function dependency(name) {
      if (name === "../../../db") return { getDb: () => db };
      if (name.startsWith(".")) return load(resolve(dirname(file), name + ".ts"));
      return requireDependency(name);
    }
    const exports = {};
    new Function("require", "exports", "Date", outputText)(dependency, exports, clock);
    return exports;
  }
  return load(resolve(__dirname, "../app/api/display/route.ts"));
}

async function pair(t) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  const migrations = resolve(__dirname, "../drizzle");
  for (const file of readdirSync(migrations).filter(name => name.endsWith(".sql")).sort()) {
    sqlite.exec(readFileSync(resolve(migrations, file), "utf8"));
  }
  const db = drizzle(async (sql, params, method) => {
    const query = sqlite.prepare(sql);
    query.setReturnArrays(true);
    return { rows: query[method](...params) };
  });
  let now = Date.now();
  const route = loadRoute(db, { now: () => now });

  async function send(method, token, body, expected = 200, etag) {
    const headers = { "Content-Type": "application/json" };
    if (token) headers.Authorization = "Bearer " + token;
    if (etag) headers["If-None-Match"] = etag;
    const response = await route[method](new Request("https://solver.test/api/display", {
      method, headers, body: JSON.stringify(body),
    }));
    const data = response.status === 304 ? null : await response.json();
    assert.equal(response.status, expected, method + ": " + JSON.stringify(data));
    return { data, etag: response.headers.get("etag") };
  }
  const { data: writer } = await send("POST", null, { action: "create" }, 201);
  const { data: viewer } = await send("POST", null, { action: "join", code: writer.code });
  return {
    put: state => send("PUT", writer.token, state),
    patch: (command, expected) => send("PATCH", viewer.token, command, expected),
    get: (etag, expected) => send("GET", writer.token, undefined, expected, etag),
    advance: ms => { now += ms; },
  };
}

function question(revision = 1) {
  const historyId = randomUUID();
  return {
    revision,
    snapshot: {
      historyId, title: "求和", kind: "algorithm", phase: "collecting", statement: "求数组元素之和",
      summary: "", approach: "", code: "", complexity: "", options: [], selectedOptions: [],
    },
    scanStatus: {
      message: "", collection: null, missing: [], partialAnswer: false, nextQuestionId: historyId,
      captureControl: {
        id: randomUUID(), scanId: randomUUID(), target: "statement",
        autoContinue: false, canUndo: true, canAdvance: true,
      },
    },
  };
}

function click(state, action) {
  const { id, scanId } = state.scanStatus.captureControl;
  return { id, scanId, action };
}

test("the first manual scan can start with an editor before any question exists", async t => {
  const room = await pair(t);
  const state = question();
  state.snapshot = null;
  delete state.scanStatus.nextQuestionId;
  state.scanStatus.captureControl.canAdvance = false;
  state.scanStatus.captureControl.canUndo = false;
  await room.put(state);
  const command = click(state, "scan_editor");
  await room.patch(click(state, "solve_current"), 409);
  await room.patch(command);
  assert.deepEqual((await room.get()).data.captureRequest, command);
  await room.put(question(2));
  await room.patch(command, 409);
  assert.equal((await room.get()).data.captureRequest, undefined);
});

test("each click survives polling and preview writes until the scanner rotates scanId", async t => {
  const room = await pair(t);
  const state = question();
  const control = state.scanStatus.captureControl;
  for (const action of ["scan_editor", "scan_statement", "toggle_auto", "undo_frame", "solve_current"]) {
    control.target = action === "scan_statement" ? "editor" : "statement";
    const command = click(state, action);
    await room.put(state);
    const before = await room.get();
    assert.ok(before.etag);
    await room.patch(command);
    const pending = await room.get(before.etag);
    assert.notEqual(pending.etag, before.etag);
    assert.deepEqual(pending.data.captureRequest, command);
    await room.get(pending.etag, 304);
    await room.patch(click(state, action === "toggle_auto" ? "scan_statement" : "toggle_auto"), 409);
    state.revision++;
    await room.put(state);
    assert.deepEqual((await room.get()).data.captureRequest, command);
    control.scanId = randomUUID();
    state.revision++;
    await room.put(state);
    assert.equal((await room.get()).data.captureRequest, undefined);
    await room.patch(command, 409);
    state.revision++;
  }
});

test("force solve is a separate paired action for incomplete or failed algorithm captures", async t => {
  const room = await pair(t);
  const state = question();
  const control = state.scanStatus.captureControl;
  control.canAdvance = false;
  control.canForceSolve = true;
  control.editorGap = "编辑器第 2 行未读清";
  for (const phase of ["collecting", "failed"]) {
    state.snapshot.phase = phase;
    const command = click(state, "force_solve");
    await room.put(state);
    await room.patch(click(state, "solve_current"), 409);
    await room.patch(command);
    assert.deepEqual((await room.get()).data.captureRequest, command);
    control.scanId = randomUUID();
    state.revision++;
    await room.put(state);
    await room.patch(command, 409);
    state.revision++;
  }
  for (const block of [{ canForceSolve: false }, { readingCode: true }, { busy: true }]) {
    state.scanStatus.captureControl = { ...control, ...block };
    await room.put(state);
    await room.patch(click(state, "force_solve"), 409);
    state.revision++;
  }
  state.scanStatus.captureControl = control;
  state.snapshot.kind = "single_choice";
  await room.put(state);
  await room.patch(click(state, "force_solve"), 409);
});

test("disabled operations, unsupported targets and stale controls are refused", async t => {
  const room = await pair(t);
  const state = question();
  const control = state.scanStatus.captureControl;
  control.canUndo = control.canAdvance = false;
  state.snapshot.kind = "single_choice";
  await room.put(state);
  for (const action of ["scan_editor", "solve_current", "undo_frame"]) {
    await room.patch(click(state, action), 409);
  }
  await room.patch({ ...click(state, "scan_statement"), id: randomUUID() }, 409);
  await room.patch({ id: control.id, action: "toggle_auto" }, 400);
  await room.patch({ ...click(state, "scan_statement"), issuedAt: Date.now() }, 400);
  assert.equal((await room.get()).data.captureRequest, undefined);
  await room.patch(click(state, "scan_statement"));
});

test("legacy controls accept only their selected capture target", async t => {
  const room = await pair(t);
  const state = question();
  delete state.scanStatus.captureControl.autoContinue;
  await room.put(state);
  await room.patch(click(state, "scan_editor"), 409);
  await room.patch(click(state, "scan_statement"));
});

test("next_question preempts a click, survives a phase change and cannot skip a later question", async t => {
  const room = await pair(t);
  const state = question();
  const next = { action: "next_question", id: state.snapshot.historyId };
  const oldClick = click(state, "scan_editor");
  await room.put(state);
  await room.patch(oldClick);
  await room.patch(next);
  await room.patch(oldClick, 409);
  state.snapshot.phase = "solving";
  delete state.scanStatus.captureControl;
  await room.put({ ...state, revision: 2 });
  assert.deepEqual((await room.get()).data.captureRequest, next);

  const fresh = question(3);
  await room.put(fresh);
  await room.put(state); // delayed older revision
  await room.patch(next, 409);
  await room.patch(oldClick, 409);
  const { data } = await room.get();
  assert.equal(data.snapshot.historyId, fresh.snapshot.historyId);
  assert.equal(data.captureRequest, undefined);
  await room.patch(click(fresh, "scan_statement"));
});

test("a camera click expiring after eight seconds invalidates a cached poll", async t => {
  const room = await pair(t);
  const state = question();
  await room.put(state);
  const command = click(state, "scan_statement");
  await room.patch(command);
  const initial = await room.get();
  room.advance(8_001);
  const expired = await room.get(initial.etag);
  assert.deepEqual(expired.data.captureRequest, { ...command, expired: true });
  await room.get(expired.etag, 304);
  state.scanStatus.captureControl.scanId = randomUUID();
  await room.put({ ...state, revision: 2 });
  await room.patch(command, 409);
  await room.patch(click(state, "scan_statement"));
  assert.deepEqual((await room.get()).data.captureRequest, click(state, "scan_statement"));
});

test("a duplicate PATCH and an intervening preview cannot extend the original click lifetime", async t => {
  const room = await pair(t);
  const state = question();
  const command = click(state, "scan_editor");
  await room.put(state);
  await room.patch(command);
  room.advance(7_000);
  await room.put({ ...state, revision: 2 });
  await room.patch(command);
  room.advance(1_001);
  assert.deepEqual((await room.get()).data.captureRequest, { ...command, expired: true });
});

test("reading pairs only accept code, with append bound to exactly one held analysis", async t => {
  const room = await pair(t);
  const state = question();
  const capture = state.scanStatus.captureControl;
  Object.assign(capture, { readingCode: true, target: "editor" });
  Object.assign(state.snapshot, { readingCode: true, firstLine: 37, statement: "",
    sourceRows: [{line:37,text:"return 42;"}] });
  state.scanStatus.readingCode = true;
  await room.put(state);
  assert.deepEqual((await room.get()).data.snapshot.sourceRows, state.snapshot.sourceRows);
  await room.patch(click(state, "scan_statement"), 409);
  await room.patch(click(state, "scan_editor"));
  delete state.scanStatus.captureControl;
  Object.assign(state.snapshot, { phase: "solved", code:"return 42;", approach: "第 37 行直接返回。", sourceRows: undefined });
  const id = randomUUID();
  const command = { action: "append_code", id };
  state.scanStatus.hold = { id };
  await room.put({ ...state, revision: 2 });
  await room.patch(command);
  await room.put({ ...state, revision: 3 });
  assert.deepEqual((await room.get()).data.captureRequest, command);
  state.scanStatus.hold = {id: randomUUID()};
  await room.put({ ...state, revision: 4 });
  assert.equal((await room.get()).data.captureRequest, undefined);
  await room.patch(command, 409);
  state.snapshot.readingCode = false;
  await room.put({ ...state, revision: 5 });
  await room.patch({ ...command, id: state.scanStatus.hold.id }, 409);
});

test("image reading sessions let a viewer request analysis but never trigger a camera", async t => {
  const room = await pair(t);
  const state = question();
  Object.assign(state.scanStatus.captureControl, { readingCode: true, target: "editor", imagesOnly: true });
  await room.put(state);
  await room.patch(click(state, "scan_editor"), 409);
  await room.patch(click(state, "scan_statement"), 409);
  await room.patch(click(state, "toggle_auto"), 409);
  await room.patch(click(state, "solve_current"));
});
