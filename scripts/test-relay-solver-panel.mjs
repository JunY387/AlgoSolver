import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { setImmediate as tick } from "node:timers/promises";
import ts from "typescript";

// Use the real camera encoder, scan hook and Relay adapter with synthetic
// canvas frames, memory-only storage and a fake HTTP boundary.
const app = resolve(import.meta.dirname, "../app");
const compiled = new Map();
function setup() {
  let snapshot;
  const requests = [], replies = [], draws = [];
  const track = { readyState: "live", enabled: true, muted: false, stop: () => assert.fail("receiver stopped the camera") };
  const stream = { getVideoTracks: () => [track] };
  const video = { videoWidth: 1280, videoHeight: 720, readyState: 4, paused: false, pause() { this.paused = true; } };
  const clock = { ms: 0, now() { return this.ms; } };
  const document = {
    hidden: false, changed: false,
    createElement: () => ({
      getContext: () => ({
        fillText() {}, fillRect() {}, drawImage: (...args) => draws.push(args),
        getImageData(x, y, w, h) {
          const data = new Uint8Array(w * h * 4);
          if (document.changed) data.fill(255, 0, data.length / 2);
          return { data };
        },
      }),
      toBlob: (done, type) => setImmediate(() => done(new Blob(["test"], { type }))),
    }),
  };
  const modules = new Map([
    ["react", {
      useRef: current => ({ current }), useEffect: effect => effect(),
      useState: initial => [initial, updated => { snapshot = updated; }],
    }],
    [resolve(app, "scan-history"), { historyFromEntry: item => item, saveScanHistory() {} }],
    [resolve(app, "source-photo"), { sourcePhotoPreview: async () => "", conflictPhoto: async () => null }],
  ]);
  async function fetch(path, { headers, signal, body }) {
    requests.push({ path, headers, signal, body });
    assert.ok(replies.length, "unexpected HTTP request");
    return Response.json(await replies.shift());
  }
  function load(path) {
    if (modules.has(path)) return modules.get(path);
    const file = path + ".ts";
    if (!compiled.has(file)) {
      const { outputText } = ts.transpileModule(readFileSync(file, "utf8"), {
        fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
      });
      compiled.set(file, new Function("exports", "require", "fetch", "document", "HTMLMediaElement", "performance", outputText));
    }
    const exports = {};
    modules.set(path, exports);
    const require = createRequire(file);
    compiled.get(file)(exports, dep => dep.startsWith(".") ? load(resolve(dirname(file), dep)) :
      modules.get(dep) ?? require(dep), fetch, document, { HAVE_CURRENT_DATA: 2 }, clock);
    return exports;
  }

  const scan = load(resolve(app, "scan-session")).useScanSession(() => {}, () => false);
  scan.start("sk-test-placeholder");
  const { solverSession } = load(resolve(app, "relay/solver/session"));
  const { attachFeed } = load(resolve(app, "relay/solver/feed"));
  const source = attachFeed(video, stream);
  return {
    video, track, stream, scan, source, requests, replies, draws, document, clock,
    get solver() { return solverSession({ ...scan, snapshot }); },
  };
}

const statement = {
  status: "detected", kind: "algorithm", number: "1", title: "Reverse", identity: "reverse",
  statement: "Reverse an array.", summary: "", message: "",
};
const answer = {
  ...statement, status: "solved", code: "def reverse(a):\n    return a[::-1]",
  approach: "Use slicing.", complexity: "O(n)",
};

test("no first automatic shot and no upload of a JPEG that finishes after returning to Relay", async () => {
  const s = setup();
  await s.source.take(s.solver);
  assert.equal(s.draws.length, 0);
  const pending = s.source.take(s.solver, "statement");
  assert.ok(s.draws.length);
  s.source.detach();
  await pending;
  assert.equal(s.video.srcObject, null);
  assert.equal(s.requests.length, 0);
  assert.equal(s.track.readyState, "live");
});

test("manual multi-frame capture, editor, solve and next question stay on the display", async () => {
  const s = setup();
  s.replies.push(statement, { ...statement, statement: "Keep the original intact." }, {
    status: "visible", mode: "function", firstLine: 1, lastLine: 2, atEnd: true,
    rows: [
      { line: 1, text: "def reverse(a):", gutterY: 40, codeY: 40 },
      { line: 2, text: "    pass", gutterY: 80, codeY: 80 },
    ],
  }, answer);
  await s.source.take(s.solver, "statement");
  assert.equal(s.solver.current.statementTranscript, statement.statement);
  assert.equal(s.solver.canAuto, true);
  assert.deepEqual(s.draws.at(-1).slice(1, 5), [0, 0, 1280, 720]);
  assert.equal(s.requests[0].body.get("photo").type, "image/jpeg");
  await s.source.take(s.solver, "statement");
  assert.match(s.solver.current.statementTranscript, /Keep the original/);
  s.solver.beginEditor?.();
  await s.source.take(s.solver, "editor");
  assert.equal(s.solver.current.editorCollection.rows.length, 2);
  s.solver.solve();
  await tick();
  assert.deepEqual(s.requests.map(r => r.path.split("?")[0]),
    ["/api/detect", "/api/detect", "/api/detect", "/api/solve-recognized"]);
  assert.ok(s.requests.every(r => r.headers["X-OpenAI-Key"] === "sk-test-placeholder"));
  assert.match(JSON.parse(s.requests.at(-1).body).template, /def reverse/);
  assert.equal(s.solver.current.answer.code, answer.code);
  s.scan.nextQuestion(s.solver.current.historyId);
  assert.equal(s.solver.current, undefined);
  assert.equal(s.solver.canAuto, false);
});

test("automatic continuation accepts a new steady view once, only after the first manual shot", async () => {
  const s = setup();
  s.replies.push(statement, { ...statement, statement: "Keep the original intact." });
  await s.source.take(s.solver, "statement");
  s.clock.ms = 5000;
  await s.source.take(s.solver);
  s.document.changed = true;
  await s.source.take(s.solver);
  assert.equal(s.requests.length, 1);
  s.clock.ms += 1500;
  await s.source.take(s.solver);
  assert.equal(s.requests.length, 2);
  assert.match(s.solver.current.statementTranscript, /Keep the original/);
  s.clock.ms += 5000;
  await s.source.take(s.solver);
  assert.equal(s.requests.length, 2);
});

test("muted and hidden cameras cannot be read; pause cancels an unfinished scan without losing earlier pages", async () => {
  const s = setup();
  s.track.enabled = false;
  await assert.rejects(s.source.take(s.solver, "statement"), /画面/);
  s.track.enabled = true;
  s.track.muted = true;
  await assert.rejects(s.source.take(s.solver, "statement"), /画面/);
  s.track.muted = false;
  s.document.hidden = true;
  await assert.rejects(s.source.take(s.solver, "statement"), /画面/);
  assert.equal(s.draws.length, 0);
  s.document.hidden = false;
  const late = Promise.withResolvers();
  s.replies.push(statement, late.promise, answer);
  await s.source.take(s.solver, "statement");
  const pending = s.source.take(s.solver, "statement");
  await tick();
  s.source.detach();
  s.scan.pauseDetection();
  assert.equal(s.requests[1].signal.aborted, true);
  late.resolve({ ...statement, statement: "Must be ignored." });
  await pending;
  assert.equal(s.solver.current.statementTranscript, statement.statement);
  s.solver.solve();
  await tick();
  assert.equal(s.solver.current.answer.code, answer.code);
});
