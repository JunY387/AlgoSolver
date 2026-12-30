/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS test runner. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { resolve } = require("node:path");
const test = require("node:test");
const { setImmediate: settle } = require("node:timers/promises");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Execute the same hook, transcript merge, conflict handling, and row validation as
// the scanner. Only React, the camera preview, storage and HTTP are replaced.
const compiled = new Map();
function scanner() {
  let snapshot;
  const requests = [], replies = [], archives = [], voice = [];
  const modules = new Map([
    ["react", {
      useEffect: effect => effect(),
      useRef: current => ({ current }),
      useState: initial => [initial, value => { snapshot = value; }],
    }],
    ["./scan-history", {
      historyFromEntry: entry => entry,
      saveScanHistory: (entry, version) => archives.push({ entry, version }),
    }],
    ["./source-photo", { sourcePhotoPreview: async photo => photo.text(), conflictPhoto: async () => null }],
  ]);
  async function fetch(path, { body, signal }) {
    requests.push({ path, body: typeof body === "string" ? JSON.parse(body) : body, signal });
    if (!replies.length) throw new Error("Unexpected request to " + path);
    // Deliberately allow an aborted request to finish to exercise stale-result handling.
    return Response.json(await replies.shift());
  }
  function load(name) {
    if (modules.has(name)) return modules.get(name);
    const fileName = resolve(__dirname, "../app", name + ".ts");
    if (!compiled.has(name)) {
      const { outputText } = ts.transpileModule(readFileSync(fileName, "utf8"), {
        fileName, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
      });
      compiled.set(name, new Function("exports", "require", "fetch", outputText));
    }
    const exports = {};
    modules.set(name, exports);
    const requireDependency = createRequire(fileName);
    compiled.get(name)(exports, dep => dep.startsWith(".") || modules.has(dep) ? load(dep) : requireDependency(dep), fetch);
    return exports;
  }
  const session = load("./scan-session").useScanSession(event => voice.push(event), () => false);
  session.start("sk-test-placeholder");
  const photo = () => new Blob(["frame-" + requests.length], { type: "image/jpeg" });
  async function capture(action, response) {
    if (action) session.click(action);
    const manual = action ? snapshot.manualCapture : undefined;
    if (action) assert.equal(manual?.action, action);
    replies.push(response);
    try {
      return await session.scanFrame(photo(), manual, snapshot.currentId);
    } finally {
      if (manual) session.finishManualScan(manual.scanId);
    }
  }
  return {
    session, requests, archives, voice, photo,
    get snapshot() { return snapshot; },
    get control() { return snapshot.captureControl; },
    get entry() { return snapshot.entries.find(item => item.id === snapshot.currentId); },
    statement: value => capture("scan_statement", value),
    editor: value => capture("scan_editor", value),
    auto: value => capture(undefined, value),
    solve(value) { replies.push(value); session.click("solve_current"); },
    force(value) { replies.push(value); session.click("force_solve"); },
  };
}

const intro = "Given a list of integers, calculate the sum of the positive values.";
const detail = "Return zero if the list contains no positive values.";
const problem = (statement = intro, overrides = {}) => ({
  status: "partial", kind: "algorithm", title: "Q1 Sum", number: "Q1", identity: "sum",
  summary: "", statement, message: "", continuation: "after", ...overrides,
});
const row = (line, text) => ({ line, text, gutterY: 20 * line, codeY: text ? 20 * line : -1 });
const editor = (...rows) => ({
  status: "visible", firstLine: rows[0].line, lastLine: rows.at(-1).line, rows, mode: "function", atEnd: false,
});
const signature = row(1, "def total(values):");
const hint = row(2, "    # Return the sum of positive values.");
const placeholder = row(3, "    pass");
const answer = {
  status: "solved", kind: "algorithm", title: "Q1 Sum", statement: intro, message: "",
  summary: "Sum", approach: "Accumulate positive integers.", complexity: "O(n)", code: "def total(values):\n    return sum(x for x in values)",
};

test("a click starts the question, auto adds pages, repeated frames do not replace the undo point", async () => {
  const s = scanner();
  assert.equal(await s.session.scanFrame(s.photo(), undefined, null), null);
  assert.equal(s.requests.length, 0);
  assert.equal(await s.statement(problem()), "detected");
  const first = s.entry;
  assert.equal(first.collection.frames, 1);
  assert.equal(s.control.canUndo, false);
  assert.equal(s.snapshot.manualCapture, undefined);
  assert.match(s.requests[0].path, /part=statement&collect=1/);
  const second = problem(detail, { title: "", number: "", continuation: "before" });
  assert.equal(await s.auto(second), "detected");
  assert.match(s.requests[1].path, /current=algorithm/);
  assert.equal(s.entry.id, first.id);
  assert.ok(s.entry.statementTranscript.includes(intro) && s.entry.statementTranscript.includes(detail));
  assert.equal(s.entry.collection.frames, 2);
  assert.equal(s.control.canUndo, true);
  const merged = s.entry;
  await s.statement(second);
  assert.equal(s.entry, merged);
  assert.equal(s.archives.length, 2);
  s.session.click("undo_frame");
  assert.equal(s.entry.statementTranscript, first.statementTranscript);
  assert.equal(s.entry.statementPhoto, first.statementPhoto);
  assert.equal(s.entry.historyId, first.historyId);
  assert.equal(s.entry.problem.number, first.problem.number);
  assert.equal(s.entry.id, first.id);
  assert.equal(s.control.autoContinue, false);
  assert.equal(s.control.canUndo, false);
  assert.equal(await s.session.scanFrame(s.photo(), undefined, first.id), null);
  assert.equal(s.requests.length, 3);
  assert.deepEqual(s.archives.map(a => a.version), [1, 2, 3]);
  await s.statement(second);
  assert.equal(s.entry.collection.frames, 2);
  assert.equal(s.snapshot.entries.length, 1);
});

test("a suspected heading change pauses auto; a manual scan still appends to the pinned question", async () => {
  const s = scanner();
  await s.statement(problem());
  const first = s.entry;
  const misread = problem(detail, { number: "Q7", title: "Q7 Sum" });
  assert.equal(await s.auto(misread), "ignored");
  assert.equal(s.control.autoContinue, false);
  assert.equal(s.entry, first);
  assert.equal(await s.statement(misread), "detected");
  assert.equal(s.entry.id, first.id);
  assert.equal(s.entry.problem.number, "Q1");
  assert.ok(s.entry.statementTranscript.includes(detail));
  s.session.click("toggle_auto");
  assert.equal(s.control.autoContinue, true);
});

test("a statement remains usable after a scan without reliable editor numbers", async () => {
  const s = scanner();
  await s.statement(problem());
  const first = s.entry;
  assert.equal(await s.editor(editor({ line: 1, text: signature.text })), "unreadable");
  assert.equal(s.entry, first);
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, true);
  s.force(answer);
  const { body } = s.requests.at(-1);
  assert.equal(body.forceSolve, true);
  assert.equal(body.editor.coverage, "not_visible");
  assert.equal(body.statement, intro);
  assert.equal(body.template, undefined);
  assert.equal(body.editorRows, undefined);
  await settle();
  assert.equal(s.entry.phase, "solved");
});

test("a gap can be solved immediately using just the real numbered rows with or without a statement", async () => {
  for (const withStatement of [false, true]) {
    const s = scanner();
    if (withStatement) await s.statement(problem(intro, { status: "detected", continuation: "none" }));
    const rows = [signature, placeholder];
    await s.editor(editor(...rows));
    assert.match(s.control.editorGap, /第 2 行.*强制解题/);
    assert.equal(s.control.canAdvance, false);
    assert.equal(s.control.canForceSolve, true);
    s.force({ ...answer, message: "候选代码，已推测缺行。" });
    assert.equal(s.entry.phase, "solving");
    assert.equal(s.entry.partialAnswer, true);
    assert.equal(s.requests.at(-1).path, "/api/solve-recognized");
    const { body } = s.requests.at(-1);
    assert.deepEqual(body.editor, { mode: "function", coverage: "partial" });
    assert.deepEqual(body.editorRows, rows.map(({ line, text }) => ({ line, text })));
    assert.equal(body.editorLastLine, 3);
    assert.equal(body.allowPartial, true);
    assert.equal(body.forceSolve, true);
    assert.equal(body.statement, withStatement ? intro : "");
    assert.equal(body.template, undefined);
    await settle();
    assert.equal(s.entry.phase, "solved");
    assert.equal(s.entry.answer.code, answer.code);
    assert.match(s.entry.answer.message, /推测缺行/);
    assert.deepEqual(s.entry.editorCollection.rows, body.editorRows);
  }
});

test("a voluntary numbered rescan fills a gap before solving with an intact template", async () => {
  const s = scanner();
  await s.statement(problem());
  const first = s.entry;
  assert.equal(await s.editor(editor(signature, placeholder)), "detected");
  assert.match(s.control.editorGap, /第 2 行/);
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, true);
  s.session.click("solve_current");
  assert.equal(s.requests.length, 2);
  assert.equal(s.entry.phase, "collecting");
  assert.equal(await s.auto(editor(signature, hint, placeholder)), "detected");
  assert.equal(s.requests.at(-1).path, "/api/detect?part=editor");
  assert.equal(s.control.editorGap, undefined);
  assert.equal(s.control.canAdvance, true);
  assert.equal(await s.editor(editor(signature, hint, placeholder)), "ignored");
  assert.equal(s.entry.editorCollection.frames, 2);
  s.solve(answer);
  assert.equal(s.entry.phase, "solving");
  assert.equal(s.requests.at(-1).path, "/api/solve-recognized");
  const submitted = s.requests.at(-1).body;
  assert.equal(submitted.template, [signature, hint, placeholder].map(r => r.text).join("\n"));
  assert.equal(submitted.statement, intro);
  assert.equal(submitted.editor.coverage, "complete");
  assert.equal(submitted.forceSolve, undefined);
  assert.equal(submitted.editorRows, undefined);
  assert.equal(submitted.editorLastLine, undefined);
  await settle();
  assert.equal(s.entry.phase, "solved");
  assert.equal(s.entry.answer.code, answer.code);
  assert.deepEqual(s.voice.map(event => event.type), ["recognized", "solved"]);
  assert.ok(s.snapshot.hold);
  assert.equal(await s.session.scanFrame(s.photo(), undefined, first.id), null);
});

test("editor-first capture can solve from numbered source, or take a statement without losing the source", async () => {
  const s = scanner();
  await s.editor(editor(signature, hint, placeholder));
  const first = s.entry;
  assert.equal(first.statementTranscript, "");
  await s.statement(problem());
  assert.equal(s.entry.id, first.id);
  assert.equal(s.entry.problem.title, "Q1 Sum");
  assert.deepEqual(s.entry.editorCollection, first.editorCollection);
  s.session.click("undo_frame");
  assert.equal(s.control.target, "editor");
  assert.equal(s.entry.statementTranscript, "");
  s.solve(answer);
  assert.equal(s.requests.at(-1).body.statement, s.requests.at(-1).body.template);
  assert.match(s.requests.at(-1).body.template, /# Return/);
  await settle();
  assert.equal(s.entry.phase, "solved");
});

test("glare preserves the observed end and partial evidence even if it hides every new row", async () => {
  for (const withSource of [false, true]) {
    const s = scanner();
    await s.statement(problem());
    if (withSource) await s.editor(editor(signature));
    await s.editor({ status: "unreadable", firstLine: 2, lastLine: 3, rows: [] });
    assert.equal(s.control.canAdvance, false);
    assert.equal(s.control.canForceSolve, true);
    s.force(answer);
    const { body } = s.requests.at(-1);
    assert.equal(body.editor.coverage, "partial");
    assert.equal(body.editorLastLine, 3);
    assert.equal(body.allowPartial, true);
    assert.equal(body.template, undefined);
    assert.deepEqual(body.editorRows, withSource ? [{ line: 1, text: signature.text }] : []);
    await settle();
    assert.equal(s.entry.phase, "solved");
  }
});

test("a gap after the last captured line stays visible while the statement is extended", async () => {
  const s = scanner();
  await s.statement(problem());
  await s.editor(editor(signature));
  assert.equal(s.control.canAdvance, true);
  await s.editor({ status: "unreadable", firstLine: 2, lastLine: 3, rows: [] });
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, true);
  assert.match(s.control.editorGap, /第 2–3 行/);
  assert.deepEqual(s.entry.editorCollection.rows.map(row => row.line), [1]);
  await s.statement(problem(detail));
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, true);
  assert.match(s.control.editorGap, /第 2–3 行/);
  await s.editor(editor(hint, placeholder));
  assert.equal(s.control.editorGap, undefined);
  assert.equal(s.control.canAdvance, true);
});

test("a numbered empty editor is a valid capture but supplies no problem by itself", async () => {
  const s = scanner();
  assert.equal(await s.editor(editor(row(1, ""))), "detected");
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, false);
  s.session.click("force_solve");
  s.session.click("solve_current");
  assert.equal(s.requests.length, 1);
  const first = s.entry;
  await s.statement(problem());
  assert.equal(s.control.canAdvance, true);
  assert.equal(s.entry.id, first.id);
  assert.deepEqual(s.entry.editorCollection.rows, [{ line: 1, text: "" }]);
});

test("an expired or replayed display click cannot trigger a capture or solve a later page", async () => {
  const s = scanner();
  const expired = { action: "scan_statement", id: s.control.id, scanId: s.control.scanId };
  s.session.handleCaptureRequest({ ...expired, expired: true });
  s.session.handleCaptureRequest(expired);
  assert.equal(s.snapshot.manualCapture, undefined);
  assert.equal(s.requests.length, 0);
  await s.statement(problem());
  const old = { action: "solve_current", id: s.control.id, scanId: s.control.scanId };
  await s.auto(problem(detail));
  s.session.handleCaptureRequest(old);
  assert.equal(s.requests.length, 2);
  assert.equal(s.entry.phase, "collecting");
});

test("a double click has one capture ticket and a camera failure releases it without replay", async () => {
  const s = scanner();
  s.session.click("scan_statement");
  const ticket = s.snapshot.manualCapture;
  s.session.click("scan_editor");
  assert.equal(s.snapshot.manualCapture, ticket);
  assert.equal(s.control.busy, true);
  s.session.finishManualScan(ticket.scanId, "Camera disconnected");
  assert.equal(s.snapshot.message, "Camera disconnected");
  assert.equal(s.control.busy, false);
  assert.equal(await s.session.scanFrame(s.photo(), ticket, null), null);
  assert.equal(s.requests.length, 0);
  assert.equal(await s.statement(problem()), "detected");
  assert.equal(s.control.busy, false);
  assert.equal(s.entry.collection.frames, 1);
});

test("a failed solve can be forced immediately with the original captured code and no extra camera frame", async () => {
  const s = scanner();
  await s.statement(problem());
  const rows = [signature, row(2, "    if not values:"), row(3, "        return"), row(4, "    for x in values:"), row(5, "    for x in values:")];
  await s.editor(editor(...rows));
  const id = s.entry.id;
  s.solve({ ...answer, status: "unreadable", code: "", message: "请核实已有实现。" });
  await settle();
  assert.equal(s.entry.phase, "failed");
  assert.equal(s.control.canForceSolve, true);
  const count = s.requests.length;
  s.force(answer);
  const { path, body } = s.requests.at(-1);
  assert.equal(path, "/api/solve-recognized");
  assert.equal(body.forceSolve, true);
  assert.equal(body.template, rows.map(row => row.text).join("\n"));
  assert.equal(body.editor.coverage, "complete");
  assert.equal(body.allowPartial, true);
  assert.equal(body.editorRows, undefined);
  await settle();
  assert.equal(s.requests.length, count + 1);
  assert.equal(s.entry.id, id);
  assert.equal(s.entry.phase, "solved");
  assert.equal(s.entry.answer.code, answer.code);
  assert.deepEqual(s.voice.map(event => event.type), ["recognized", "solved"]);
});

test("an unreadable solve can be supplemented in the same session without duplicating the announcement", async () => {
  const s = scanner();
  await s.statement(problem());
  const first = s.entry;
  s.solve({ ...answer, status: "unreadable", code: "", message: "Missing edge case" });
  await settle();
  assert.equal(s.entry.phase, "failed");
  assert.equal(s.entry.needsMore, true);
  assert.equal(s.snapshot.hold, undefined);
  await s.statement(problem(detail));
  assert.equal(s.entry.phase, "collecting");
  assert.equal(s.entry.error, undefined);
  assert.equal(s.entry.id, first.id);
  s.solve(answer);
  await settle();
  assert.equal(s.entry.phase, "solved");
  assert.equal(s.entry.historyId, first.historyId);
  assert.ok(s.requests.at(-1).body.statement.includes(detail));
  assert.deepEqual(s.voice.map(event => event.type), ["recognized", "solved"]);
});

test("choice questions still collect options, reject an editor click, and solve without a template", async () => {
  const s = scanner();
  const options = [{ label: "A", text: "2" }, { label: "B", text: "3" }];
  await s.statement(problem("One plus one?", { kind: "single_choice", options: options.slice(0, 1) }));
  assert.equal(s.control.canAdvance, false);
  assert.equal(s.control.canForceSolve, undefined);
  s.session.click("force_solve");
  assert.equal(s.requests.length, 1);
  s.session.click("scan_editor");
  assert.equal(s.snapshot.manualCapture, undefined);
  await s.statement(problem("B. 3", { kind: "single_choice", options: options.slice(1) }));
  assert.equal(s.control.canAdvance, true);
  s.solve({ ...answer, code: "", kind: "single_choice", options, selectedOptions: ["A"] });
  await settle();
  assert.equal(s.entry.phase, "solved");
  assert.deepEqual(s.entry.answer.selectedOptions, ["A"]);
  assert.deepEqual(s.requests.at(-1).body.options, options);
  assert.equal(s.requests.at(-1).body.template, undefined);
});

test("switching during a pending scan cancels the old request even if the next title and number match", async () => {
  const s = scanner();
  await s.statement(problem());
  const first = s.entry;
  const late = Promise.withResolvers();
  const pending = s.statement(late.promise);
  const request = s.requests.at(-1);
  assert.equal(s.snapshot.detectBusy, true);
  assert.equal(s.session.nextQuestion(first.historyId), true);
  assert.equal(request.signal.aborted, true);
  assert.equal(s.snapshot.currentId, null);
  assert.equal(await s.session.scanFrame(s.photo(), undefined, first.id), null);
  await s.statement(problem("Count the distinct elements of the given array."));
  const second = s.entry;
  assert.notEqual(second.id, first.id);
  assert.notEqual(second.historyId, first.historyId);
  assert.equal(second.problem.title, first.problem.title);
  late.resolve(problem(detail));
  assert.equal(await pending, null);
  assert.equal(s.entry, second);
  assert.equal(s.snapshot.entries.length, 2);
  assert.equal(s.session.nextQuestion(first.historyId), false);
  assert.equal(s.entry, second);
  assert.equal(s.control.canUndo, false);
});

test("a late answer cannot overwrite a new question, hold the scanner, or start playback", async () => {
  const s = scanner();
  await s.statement(problem(intro, { title: "", number: "", status: "detected", continuation: "none" }));
  const late = Promise.withResolvers();
  s.solve(late.promise);
  const request = s.requests.at(-1);
  assert.equal(request.body.editor.coverage, "not_visible");
  assert.equal(s.session.nextQuestion(), true);
  assert.equal(request.signal.aborted, true);
  await s.statement(problem());
  const current = s.entry;
  late.resolve(answer);
  await settle();
  assert.equal(s.entry, current);
  assert.equal(s.snapshot.entries[0].phase, "failed");
  assert.equal(s.snapshot.entries[0].answer, undefined);
  assert.equal(s.snapshot.hold, undefined);
  assert.equal(s.snapshot.pending, 0);
  assert.deepEqual(s.voice.map(event => event.type), ["recognized"]);
});

test("an unnumbered or mixed transcript cannot enter solve-mode editor collection", async () => {
  const s = scanner();
  assert.equal(await s.editor({ ...editor(signature, placeholder), unnumbered: true, lines: ["def total(values):", "    pass"] }), "unreadable");
  assert.equal(s.snapshot.currentId, null);
  assert.equal(s.control.canAdvance, false);
  await s.editor(editor(signature));
  await s.editor({status: "visible", unnumbered: true, lines: ["    return sum(values)"]});
  assert.deepEqual(s.entry.editorCollection.rows, [{line:1,text:signature.text}]);
  assert.ok(!s.entry.readFrames);
});
