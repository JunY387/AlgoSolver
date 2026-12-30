/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS test runner. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { resolve } = require("node:path");
const test = require("node:test");
const { setImmediate: settle } = require("node:timers/promises");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Run the actual hook and editor collection logic, without a browser or network.
const factories = new Map();
const detect = "/api/detect?part=editor&mode=read";
const explain = "/api/stitch-code";
function reader(t, imagesOnly = false) {
  let state, response;
  const requests = [], history = [];
  const modules = new Map([
    ["react", { useRef: current => ({ current }), useEffect: fn => fn(),
      useState: value => [value, update => { state = update; }] }],
    ["./scan-history", { historyFromEntry: e => e, saveScanHistory: e => history.push(e) }],
    ["./source-photo", { sourcePhotoPreview: photo => photo.text(), conflictPhoto: async () => null }],
  ]);
  async function fetch(path, { method, body, signal }) {
    requests.push({ method, path, body: typeof body === "string" ? JSON.parse(body) : body, signal });
    // Simulate servers which deliver stale results even after local cancellation.
    return Response.json(await response);
  }
  function load(name) {
    if (modules.has(name)) return modules.get(name);
    const fileName = resolve(__dirname, "../app", name + ".ts");
    if (!factories.has(name)) {
      const { outputText } = ts.transpileModule(readFileSync(fileName, "utf8"), {
        fileName, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
      });
      factories.set(name, new Function("exports", "require", "fetch", outputText));
    }
    const exports = {}, external = createRequire(fileName);
    modules.set(name, exports);
    factories.get(name)(exports, key => key.startsWith(".") || modules.has(key) ? load(key) : external(key), fetch);
    return exports;
  }
  const session = load("./scan-session").useScanSession(() => {}, () => false);
  session.start("test-key", "read", imagesOnly);
  t.after(() => {
    for (const { method, path } of requests) {
      assert.equal(method, "POST");
      assert.ok(path === detect || path === explain, "Unexpected route in read mode: " + path);
    }
  });
  return {
    session, requests, history,
    get state() { return state; },
    get control() { return state.captureControl; },
    get entry() { return state.entries.find(e => e.id === state.currentId); },
    async scan(value, auto = false) {
      if (!auto) session.click("scan_editor");
      const ticket = auto ? undefined : state.manualCapture;
      if (!auto) assert.equal(ticket?.action, "scan_editor");
      response = value;
      const photo = new Blob(["capture-" + requests.length], { type: "image/jpeg" });
      try {
        return await session.scanFrame(photo, ticket, state.currentId);
      } finally {
        if (ticket) session.finishManualScan(ticket.scanId);
      }
    },
    addImage(value) { response = value; return session.addCodeImage(new Blob(["image-" + requests.length], { type: "image/jpeg" })); },
    explain(value) { response = value; session.click("solve_current"); },
    retry(value) { response = value; session.retry(state.currentId); },
  };
}

const source = [
  { line: 812, text: "def first(xs):" },
  { line: 813, text: "\t# Preserve this indentation" },
  { line: 814, text: "" },
  { line: 815, text: "\treturn xs[0]" },
];
const page = (...rows) => ({
  status: "visible", mode: "function", firstLine: rows[0].line, lastLine: rows.at(-1).line, atEnd: false,
  rows: rows.map(({ line, text }) => {
    const gutterY = 90 + (line - rows[0].line) * 25;
    return { line, text, gutterY, codeY: text ? gutterY + 1 : -1 };
  }),
});
// Lines 4–6 and 11–13 (zero-based) provide two independent, unique overlaps.
// The repeated calls and the empty line between them must survive every merge.
const snippet = [
  "function rankEntries(entries) {",
  "  const ready = entries.filter(item => item.ready);",
  "  const scores = new Map();",
  "  for (const item of ready) {",
  "    const previous = scores.get(item.key) ?? 0;",
  "    const weight = Math.max(item.weight, 0);",
  "    scores.set(item.key, previous + weight);",
  "    recordVisit(item.key);",
  "    recordVisit(item.key);",
  "  }",
  "",
  "  const ranks = Array.from(scores.entries());",
  "  const order = (a, b) => b[1] - a[1];",
  "  const top = ranks.sort(order).slice(0, 5);",
  "  return top.map(([key]) => key);",
  "}",
];
const unnumbered = lines => ({ status: "visible", unnumbered: true, lines });
const excerpt = (start, end) => unnumbered(snippet.slice(start, end));
const indexed = lines => lines.map((text, i) => ({ line: i + 1, text }));
const remoteClick = (r, action) => ({ action, id: r.control.id, scanId: r.control.scanId });

const result = {
  status: "solved", title: "首元素", summary: "返回列表首元素。", approach: "按下标访问。", complexity: "O(1)", message: "",
  code: "def first(xs):\n    if not xs: return None\n    return xs[0]",
  inferredLines: [2], assumptions: "根据上下文推断空列表分支。",
};

function numbered(...rows) {
  return { numbers: rows.map(row => row.line), lines: rows.map(row => row.text) };
}

function assertReady(r, count) {
  assert.equal(r.entry.frameCount, count);
  assert.equal(r.entry.readFrames.length, count);
  assert.equal(r.control.canAdvance, true);
  assert.ok(!r.entry.joinPending && !r.control.join && !r.control.editorGap);
}

function assertSubmission(r, frames) {
  const request = r.requests.at(-1);
  assert.equal(request.path, explain);
  // Readable frames may optionally include a preview. A page with no trusted
  // text must go to the stitcher as an actual image, never an invented row.
  const captured = request.body.frames.map(({ lines, numbers, image }) => {
    if (!lines) return { image };
    return numbers ? { lines, numbers } : { lines };
  });
  assert.deepEqual(captured, frames);
}

test("read mode waits for a click, then accepts even a completely obscured first frame", async t => {
  const r = reader(t);
  assert.equal(r.control.readingCode, true);
  assert.equal(r.control.target, "editor");
  r.session.click("scan_statement");
  assert.equal(r.state.manualCapture, undefined);
  assert.equal(await r.scan(page(source[0]), true), null);
  r.session.click("solve_current");
  assert.equal(r.requests.length, 0);
  assert.equal(r.state.currentId, null);
  await r.scan({ status: "unreadable", firstLine: 812, lastLine: 815, rows: [] });
  assertReady(r, 1);
  r.explain(result);
  assertSubmission(r, [{ image: "capture-0" }]);
  await settle();
  assert.equal(r.entry.phase, "solved");
  assert.equal(r.entry.answer.stitched, true);
  assert.equal(r.entry.frameCount, 1);
});

test("numbered preview sorts by actual line while the stitch request keeps overlapping pages in capture order", async t => {
  const r = reader(t);
  const pages = [source.slice(1, 3), source.slice(0, 2), source.slice(2)];
  await r.scan(page(...pages[0]));
  const id = r.entry.id;
  assert.equal(r.entry.readingCode, true);
  await r.scan(page(...pages[1]), true);
  await r.scan(page(...pages[2]));
  assertReady(r, 3);
  assert.equal(r.entry.id, id);
  assert.deepEqual(r.entry.editorCollection.rows, source);
  const original = structuredClone(r.entry.readFrames);
  r.explain(result);
  assert.equal(r.entry.phase, "solving");
  assert.deepEqual(r.requests.map(req => req.path), [detect, detect, detect, explain]);
  assertSubmission(r, pages.map(rows => numbered(...rows)));
  await settle();
  assert.equal(r.entry.phase, "solved");
  assert.equal(r.entry.answer.readingCode, true);
  assert.equal(r.entry.answer.stitched, true);
  assert.equal(r.entry.answer.firstLine, 1);
  assert.equal(r.entry.answer.code, result.code);
  assert.deepEqual(r.entry.answer.inferredLines, result.inferredLines);
  assert.equal(r.entry.answer.assumptions, result.assumptions);
  assert.equal(r.entry.answer.approach, result.approach);
  assert.deepEqual(r.entry.readFrames, original);
  assert.deepEqual(r.entry.editorCollection.rows, source);
  assert.equal(r.history.at(-1).answer.code, result.code);
});

test("visible numbers without readable text and real gaps do not block a stitch or create fake blank lines", async t => {
  const r = reader(t);
  await r.scan({ ...page(source[1], source[3]), firstLine: 812 });
  assertReady(r, 1);
  await r.scan({ status: "unreadable", rows: [], firstLine: 816, lastLine: 820 });
  assertReady(r, 2);
  await r.scan(page(source[0]));
  assertReady(r, 3);
  r.explain(result);
  assertSubmission(r, [numbered(source[1], source[3]), { image: "capture-1" }, numbered(source[0])]);
  await settle();
  assert.equal(r.entry.phase, "solved");
});

test("manual image is available for stitching before slow OCR finishes and late OCR cannot replace the result", async t => {
  const r = reader(t);
  const slow = Promise.withResolvers();
  await r.scan(slow.promise);
  assertReady(r, 1);
  assert.ok(r.entry.readFrames[0].image);
  r.explain(result);
  await settle();
  assert.equal(r.entry.phase, "solved");
  slow.resolve(excerpt(0, 7));
  await settle();
  assert.equal(r.entry.answer.code, result.code);
  assert.equal(r.entry.phase, "solved");
});

test("a delayed transcription enriches the same photo and never adds a second page", async t => {
  const r = reader(t);
  const slow = Promise.withResolvers();
  await r.scan(slow.promise);
  const firstImage = r.entry.readFrames[0].image;
  slow.resolve(excerpt(0, 7));
  await settle();
  assertReady(r, 1);
  assert.equal(r.entry.readFrames[0].image, firstImage);
  assert.deepEqual(r.entry.readFrames[0].lines, snippet.slice(0, 7));
});

test("slow auto recognition releases the camera and all three shots are enriched in capture order", { timeout: 4000 }, async t => {
  const r = reader(t);
  const first = Promise.withResolvers(), middle = Promise.withResolvers();
  await r.scan(first.promise);
  await r.scan(middle.promise, true);
  assert.equal(r.control.busy, false);
  await r.scan(excerpt(11));
  assertReady(r, 3);
  middle.resolve(excerpt(4, 14));
  await settle();
  first.resolve(excerpt(0, 7));
  await settle();
  assertReady(r, 3);
  assert.deepEqual(r.entry.readFrames.map(frame => frame.image), ["capture-0", "capture-1", "capture-2"]);
  assert.deepEqual(r.entry.editorCollection.rows, indexed(snippet));
  r.explain(result);
  assertSubmission(r, [{ lines: snippet.slice(0, 7) }, { lines: snippet.slice(4, 14) }, { lines: snippet.slice(11) }]);
  await settle();
});

test("undo discards only the last slow recognition and keeps earlier results", { timeout: 4000 }, async t => {
  const r = reader(t);
  const first = Promise.withResolvers(), middle = Promise.withResolvers(), last = Promise.withResolvers();
  await r.scan(first.promise);
  await r.scan(middle.promise);
  await r.scan(last.promise);
  first.resolve(excerpt(0, 7));
  await settle();
  r.session.click("undo_frame");
  middle.resolve(excerpt(4, 14));
  last.resolve(excerpt(11));
  await settle();
  assertReady(r, 2);
  assert.deepEqual(r.entry.editorCollection.rows, indexed(snippet.slice(0, 14)));
  r.explain(result);
  assertSubmission(r, [{ lines: snippet.slice(0, 7) }, { lines: snippet.slice(4, 14) }]);
  await settle();
});

test("automatic duplicates are ignored, manual duplicates are distinct and undoable", async t => {
  const r = reader(t);
  const screen = page(source[0], source[1]);
  await r.scan(screen);
  const first = r.entry;
  await r.scan(screen, true);
  assertReady(r, 1);
  assert.equal(r.control.canUndo, false);
  await r.scan(screen);
  assertReady(r, 2);
  assert.equal(r.control.canUndo, true);
  r.session.click("undo_frame");
  assertReady(r, 1);
  assert.equal(r.entry.id, first.id);
  assert.deepEqual(r.entry.readFrames, first.readFrames);
  assert.equal(r.control.autoContinue, false);
  assert.equal(await r.scan(page(source[2]), true), null);
  r.session.click("toggle_auto");
  await r.scan(page(source[2], source[3]), true);
  assertReady(r, 2);
  assert.deepEqual(r.entry.editorCollection.rows, source);
});

test("auto pauses on conflicting numbers; a manual click adds the conflicting evidence without another confirmation", async t => {
  const r = reader(t);
  const changed = { line: 812, text: "const first = a => a[0];" };
  await r.scan(page(source[0]));
  await r.scan(page(changed, source[1]), true);
  assertReady(r, 1);
  assert.equal(r.control.autoContinue, false);
  assert.deepEqual(r.entry.editorCollection.rows, [source[0]]);
  await r.scan(page(changed, source[1]));
  assertReady(r, 2);
  r.explain(result);
  assertSubmission(r, [numbered(source[0]), numbered(changed, source[1])]);
  await settle();
  assert.equal(r.entry.phase, "solved");
});

test("an unsuccessful stitch can be retried with all original screens, including a failed OCR capture", async t => {
  const r = reader(t);
  await r.scan(page(...source));
  await r.scan({ status: "unreadable", rows: [] });
  const first = r.entry;
  r.explain({ ...result, status: "unreadable", message: "请补充代码上下文。" });
  await settle();
  assert.equal(r.entry.phase, "failed");
  assert.equal(r.state.hold, undefined);
  assert.deepEqual(r.entry.readFrames, first.readFrames);
  r.retry(result);
  await settle();
  assert.deepEqual(r.requests.map(req => req.path), [detect, detect, explain, explain]);
  assert.deepEqual(r.requests.at(-1).body, r.requests.at(-2).body);
  assertSubmission(r, [numbered(...source), { image: "capture-1" }]);
  assert.equal(r.entry.id, first.id);
  assert.equal(r.entry.phase, "solved");
});

test("switching code cancels a pending stitch, and a late response cannot modify the new question", async t => {
  const r = reader(t);
  await r.scan(page(...source));
  const first = r.entry;
  const late = Promise.withResolvers();
  r.explain(late.promise);
  const pending = r.requests.at(-1);
  r.session.handleCaptureRequest({ action: "next_question", id: first.historyId });
  assert.equal(pending.signal.aborted, true);
  assert.equal(r.state.currentId, null);
  assert.equal(r.control.readingCode, true);
  assert.equal(r.control.target, "editor");
  await r.scan(page({ line: 812, text: "def second(xs):" }));
  const next = r.entry;
  late.resolve(result);
  await settle();
  assert.notEqual(next.id, first.id);
  assert.equal(r.entry.id, next.id);
  assert.equal(r.entry.phase, "collecting");
  assert.equal(r.entry.answer, undefined);
  assert.equal(r.state.hold, undefined);
  assertReady(r, 1);
  assert.deepEqual(r.entry.editorCollection.rows, [{ line: 812, text: "def second(xs):" }]);
});

test("a late camera frame and an earlier display click cannot be applied after a manual switch", async t => {
  const r = reader(t);
  await r.scan(excerpt(0, 7));
  const old = remoteClick(r, "solve_current");
  const late = Promise.withResolvers();
  const outstanding = r.scan(late.promise);
  const pending = r.requests.at(-1);
  r.session.handleCaptureRequest({ action: "next_question", id: r.entry.historyId });
  assert.equal(pending.signal.aborted, true);
  await r.scan(excerpt(11));
  const next = r.entry;
  r.session.handleCaptureRequest(old);
  late.resolve(excerpt(5));
  await outstanding;
  assertReady(r, 1);
  assert.equal(r.entry.id, next.id);
  assert.deepEqual(r.entry.readFrames, next.readFrames);
  assert.equal(r.requests.length, 3);
});

test("reopening an unchanged stitch uses the cached answer; even a manual repeat requires a fresh stitch", async t => {
  const r = reader(t);
  await r.scan(page(...source));
  r.explain(result);
  await settle();
  const first = r.entry;
  const oldHold = r.state.hold.id;
  r.session.handleCaptureRequest({ action: "append_code", id: oldHold });
  assert.equal(r.entry.phase, "collecting");
  assert.equal(r.control.canReturn, true);
  assertReady(r, 1);
  r.session.click("solve_current");
  await settle();
  assert.equal(r.entry.phase, "solved");
  assert.deepEqual(r.entry.answer, first.answer);
  assert.equal(r.requests.length, 2);
  r.session.appendCode(r.state.hold.id);
  await r.scan({ ...page(...source), atEnd: true });
  assertReady(r, 2);
  assert.ok(!r.control.canReturn);
  const updated = result.code.replace("return None", "return 0");
  r.explain({ ...result, code: updated });
  await settle();
  assert.equal(r.entry.historyId, first.historyId);
  assert.equal(r.entry.answer.code, updated);
  assertSubmission(r, [numbered(...source), numbered(...source)]);
  assert.equal(r.requests.filter(req => req.path === explain).length, 2);
  r.session.handleCaptureRequest({ action: "append_code", id: oldHold });
  assert.equal(r.entry.phase, "solved");
});

test("photo-only mode keeps repeated images, unreadable pages and out-of-order pages without a camera", async t => {
  const r = reader(t, true);
  assert.equal(r.control.imagesOnly, true);
  r.session.click("scan_editor");
  assert.equal(r.state.manualCapture, undefined);
  r.session.click("toggle_auto");
  assert.equal(r.control.autoContinue, false);
  await r.addImage(excerpt(0, 7));
  await r.addImage(excerpt(11));
  await r.addImage({ status: "unreadable", rows: [] });
  await r.addImage(excerpt(4, 14));
  await r.addImage(excerpt(4, 14));
  assertReady(r, 5);
  r.explain(result);
  await settle();
  assert.equal(r.entry.phase, "solved");
  const middle = { lines: snippet.slice(4, 14) };
  assertSubmission(r, [{ lines: snippet.slice(0, 7) }, { lines: snippet.slice(11) }, { image: "image-2" }, middle, middle]);
  r.session.reset();
  assert.equal(r.state.entries.length, 0);
  r.session.start("test-key");
  assert.equal(r.control.target, "statement");
  assert.ok(!r.control.readingCode);
});

test("unnumbered preview merges strong overlaps, but AI still receives all screens in their original order", async t => {
  const r = reader(t);
  await r.scan(excerpt(4, 14));
  const id = r.entry.historyId;
  assert.equal(r.entry.unnumbered, true);
  assert.deepEqual(r.entry.editorCollection.rows, indexed(snippet.slice(4, 14)));
  await r.scan(excerpt(0, 7), true);
  assert.deepEqual(r.entry.editorCollection.rows, indexed(snippet.slice(0, 14)));
  await r.scan(excerpt(11));
  assert.equal(r.entry.historyId, id);
  assertReady(r, 3);
  assert.deepEqual(r.entry.editorCollection.rows, indexed(snippet));
  r.explain(result);
  await settle();
  assertSubmission(r, [{ lines: snippet.slice(4, 14) }, { lines: snippet.slice(0, 7) }, { lines: snippet.slice(11) }]);
  assert.equal(r.entry.phase, "solved");
  assert.equal(r.entry.answer.code, result.code);
});

const repeat = snippet.slice(4, 7);
for (const [name, first, second] of [
  ["disjoint pages", snippet.slice(0, 7), snippet.slice(11)],
  ["one matching line", snippet.slice(0, 7), snippet.slice(6)],
  ["two matching lines", snippet.slice(0, 7), snippet.slice(5)],
  ["ambiguous repeated blocks", [...repeat, "    commitBatch(scores);", ...repeat], [...repeat, "    return finalizeScores(scores);"]],
]) {
  test("a second page is retained without confirmation for " + name, async t => {
    const r = reader(t);
    await r.scan(unnumbered(first));
    const stale = remoteClick(r, "solve_current");
    await r.scan(unnumbered(second));
    assertReady(r, 2);
    assert.equal(r.entry.unnumbered, true);
    r.session.handleCaptureRequest(stale);
    assert.equal(r.entry.phase, "collecting");
    r.explain(result);
    await settle();
    assertSubmission(r, [{ lines: first }, { lines: second }]);
    assert.equal(r.entry.phase, "solved");
  });
}

test("numbered and plain pages in either order are preserved without manufacturing gutter numbers", async t => {
  const r = reader(t);
  const plain = snippet.slice(0, 7);
  for (const reverse of [false, true]) {
    const pages = [page(...source), unnumbered(plain)];
    const expected = [numbered(...source), { lines: plain }];
    if (reverse) { pages.reverse(); expected.reverse(); }
    await r.scan(pages[0]);
    const id = r.entry.historyId;
    await r.scan(pages[1]);
    assertReady(r, 2);
    assert.equal(r.entry.historyId, id);
    r.explain(result);
    await settle();
    assertSubmission(r, expected);
    assert.equal(r.entry.phase, "solved");
    r.session.handleCaptureRequest({ action: "next_question", id });
  }
});

test("the 64-screen cap retains every accepted page and rejects overflow without replacing page one", async t => {
  const r = reader(t, true);
  const frames = Array.from({ length: 64 }, (_, i) => ({ lines: ["log(" + i + ")"] }));
  for (const frame of frames) await r.addImage(unnumbered(frame.lines));
  assertReady(r, 64);
  await r.addImage(unnumbered(["overflow()"]));
  assertReady(r, 64);
  r.explain(result);
  await settle();
  assertSubmission(r, frames);
  assert.equal(r.entry.phase, "solved");
});
