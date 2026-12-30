/* eslint-disable @typescript-eslint/no-require-imports -- Isolated offline tests. */
const assert = require("node:assert/strict");
const { existsSync, readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
const { createElement } = require("react");
const { renderToStaticMarkup } = require("react-dom/server");
/* eslint-enable @typescript-eslint/no-require-imports */

function load(name) {
  const base = resolve(__dirname, "../app", name);
  const fileName = existsSync(base + ".ts") ? base + ".ts" : base + ".tsx";
  const { outputText } = ts.transpileModule(readFileSync(fileName, "utf8"), {
    fileName, compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX },
  });
  const result = {};
  const requireDependency = createRequire(fileName);
  const dependency = path => path.endsWith(".css") ? {} : path.startsWith(".") ? load(path) : requireDependency(path);
  new Function("exports", "require", outputText)(result, dependency);
  return result;
}

const { startEditorCollection, collectEditorPage, editorCoverage, editorTemplate, editorGapMessage } = load("editor-collection");
const { readLocatedRows } = load("editor-image-rows");
const EditorLines = load("editor-lines").default;
const CaptureControls = load("capture-controls").default;
const row = (line, text, gutterY, codeY = text ? gutterY : -1) => ({ line, text, gutterY, codeY });
const page = (rows, atEnd = false, lastLine = rows.at(-1).line) => ({
  rows: readLocatedRows(rows), firstLine: rows[0].line, lastLine, mode: "function", atEnd,
});

test("the scanner and paired display allow solving with gaps while blocking busy or empty scans", () => {
  for (const scanner of [true, false]) {
    const html = (overrides, choice = false) => renderToStaticMarkup(createElement(CaptureControls, {
      scanner, choice, editorHasRows: true, control: { scanId: "scan", canAdvance: false, canForceSolve: true, editorGap: "未读清第 2 行", ...overrides },
    }));
    const button = overrides => html(overrides).match(/<button[^>]*>强制解题<\/button>/)[0];
    assert.match(html(), /<button[^>]*capture-solve[^>]*disabled[^>]*>确认到底并解题/);
    assert.doesNotMatch(button(), /disabled/);
    assert.match(button({ busy: true }), /disabled/);
    assert.match(button({ canForceSolve: false }), /disabled/);
    assert.doesNotMatch(html({ readingCode: true }), /强制解题/);
    assert.doesNotMatch(html({}, true), /强制解题/);
  }
});

test("slight perspective offsets survive, displaced code and unlocatable lines are not guessed", () => {
  const rows = readLocatedRows([
    row(1, "def f(x):", 100, 102),
    row(2, "    return x", 120, 141),
    row(3, "", 141),
    row(4, "f(4)", 163, 168),
    { text: "f(5)", gutterY: 185, codeY: 188 },
    { line: 6, text: "f(6)" },
    row(7, "", 230, 230),
  ]);
  assert.deepEqual(rows.map(r => r.line), [1, 3, 4]);
  const collection = collectEditorPage(startEditorCollection(), { rows, mode: "function", firstLine: 1, lastLine: 4, atEnd: true });
  assert.match(editorGapMessage(collection), /第 2 行/);
  assert.equal(editorTemplate(collection), "");
  assert.equal(editorCoverage(collection, true), "partial");
});

test("backward scrolling fills numbered gaps and preserves visible blank lines", () => {
  const tail = page([row(4, "    return x", 110), row(6, "f(1)", 150)], true);
  const partial = collectEditorPage(startEditorCollection(), tail);
  assert.match(editorGapMessage(partial), /第 1–3、5 行/);
  assert.equal(editorTemplate(partial), "");
  assert.equal(collectEditorPage(partial, tail), partial);
  const html = renderToStaticMarkup(createElement(EditorLines, { rows: partial.rows }));
  assert.match(html, /待补拍第 1–3 行/);
  assert.match(html, /待补拍第 5 行/);
  assert.equal(html.match(/class="captured-editor-line"/g).length, 2);

  const top = page([row(1, "def f(x):", 90), row(2, "    # comment", 110), row(3, "", 130), row(4, "    return x", 150)]);
  const almost = collectEditorPage(partial, top);
  assert.equal(editorCoverage(almost, true), "partial");
  assert.match(editorGapMessage(almost), /第 5 行/);
  const complete = collectEditorPage(almost, page([row(5, "", 120)]));
  assert.equal(editorGapMessage(complete), "");
  assert.equal(editorCoverage(complete, false), "complete");
  assert.equal(editorTemplate(complete), "def f(x):\n    # comment\n\n    return x\n\nf(1)");
  assert.equal(complete.frames, 3);
  assert.equal(collectEditorPage(complete, top), complete);
});

test("a visible gutter number beyond readable code requires a rescan, not an assumed blank", () => {
  const start = startEditorCollection();
  assert.equal(editorCoverage(start, true), "not_visible");
  assert.equal(editorGapMessage(start), "");
  const top = page([row(1, "def f():", 100)]);
  const first = collectEditorPage(start, top);
  assert.equal(editorGapMessage(first), "");
  assert.equal(editorCoverage(first, false), "partial");
  const clipped = collectEditorPage(first, { ...top, lastLine: 3, atEnd: true });
  assert.match(editorGapMessage(clipped), /第 2–3 行/);
  assert.equal(editorTemplate(clipped), "");
  assert.equal(editorCoverage(clipped, true), "partial");
  assert.equal(collectEditorPage(clipped, top), clipped);
  const complete = collectEditorPage(clipped, page([row(2, "    pass", 100), row(3, "", 125)], true));
  assert.equal(editorCoverage(complete, false), "complete");
  assert.equal(editorGapMessage(complete), "");
  assert.equal(editorTemplate(complete), "def f():\n    pass\n");
});
