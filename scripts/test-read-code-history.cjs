/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS test runner. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Record the text drawn on each PDF page, without Chromium or an image encoder.
function fixture() {
  const lines = [];
  const canvas = {
    getContext: () => ({
      scale() {}, fillRect() {}, fillText: value => lines.push(value),
      measureText: text => ({ width: text.length * 6 }),
    }),
    toBlob: callback => callback(new Blob(["page"], { type: "image/jpeg" })),
  };
  const modules = new Map([
    ["react", { useEffect() {}, useSyncExternalStore: (_, read) => read() }],
  ]);
  function load(name) {
    if (modules.has(name)) return modules.get(name);
    const source = readFileSync(resolve(__dirname, "../app", name + ".ts"), "utf8");
    const { outputText } = ts.transpileModule(source, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
    });
    const exports = {};
    modules.set(name, exports);
    new Function("exports", "require", "document", "indexedDB", outputText)(
      exports, load, { createElement: () => canvas }, undefined);
    return exports;
  }
  return { history: load("./scan-history"), pdf: load("./session-pdf"), lines };
}

const solved = {
  readingCode: true, firstLine: 37, status: "solved", phase: "solved", kind: "algorithm",
  title: "递增计数", number: "", statement: "", summary: "计数器加一。", approach: "返回更新后的计数。", complexity: "常数时间。",
  code: "  // ```\n\n\treturn ++count; ",
};
const sparse = [{ line: 37, text: "if (x)" }, { line: 41, text: "  return x;" }];

test("scanner, photo and paired display preserve code, line numbers and Chinese analysis", async () => {
  const { history } = fixture();
  const entry = {
    historyId: "camera", savedAt: 1, readingCode: true, phase: "collecting", editorCollection: { rows: sparse },
    problem: { number: "", kind: "algorithm", title: "代码片段", statement: "", summary: "" },
  };
  const pending = history.historyFromEntry(entry);
  assert.deepEqual(pending.sourceRows, sparse);
  assert.equal(pending.code, "");
  const ready = history.historyFromEntry({ ...entry, phase: "solved", answer: solved });
  assert.equal(ready.sourceRows, undefined);
  await history.savePhotoHistory(solved, "photo");
  const display = { ...solved, historyId: "viewer", historyVersion: 2 };
  await history.saveDisplayHistory(display, 100);
  await history.saveDisplayHistory({ ...pending, historyId: "viewer", historyVersion: 1 }, 101);
  const stored = history.useScanHistory().records;
  assert.equal(stored.length, 2);
  for (const item of [ready, ...stored]) {
    for (const field of ["readingCode", "firstLine", "title", "summary", "approach", "complexity", "code"]) {
      assert.equal(item[field], solved[field], field);
    }
  }
  await history.saveDisplayHistory({ ...pending, historyId: "incomplete" }, 102);
  assert.deepEqual(history.useScanHistory().records.find(item => item.id === "incomplete").sourceRows, sparse);
});

test("candidate notices stay separate from the answer in camera, photo and paired display history", async () => {
  const { history } = fixture();
  const answer = { ...solved, readingCode: false, code: "def f():\n    return 1", message: "候选答案，请核对原模板。" };
  const entry = history.historyFromEntry({ historyId: "camera", phase: "solved", savedAt: 1, problem: answer, answer });
  await history.savePhotoHistory(answer, "photo");
  await history.saveDisplayHistory({ ...answer, historyId: "viewer" }, 1);
  const records = history.useScanHistory().records;
  assert.equal(records.length, 2);
  for (const record of [entry, ...records]) {
    assert.equal(record.code, answer.code);
    assert.equal(record.message, answer.message);
  }
  await history.saveDisplayHistory({ ...answer, historyId: "viewer", message: undefined }, 2);
  assert.equal(history.useScanHistory().records.find(record => record.id === "viewer").message, undefined);
});

test("solve history preserves captured numbers, gaps and duplicate loops independently of the repaired answer", async () => {
  const { history } = fixture();
  const rows = [
    { line: 1, text: "class Solution:" },
    { line: 2, text: "    def merge(self, intervals):" },
    { line: 4, text: "            return" },
    { line: 6, text: "        for item in intervals:" },
    { line: 7, text: "        for item in intervals:" },
  ];
  const answer = { ...solved, firstLine: undefined, readingCode: false, code: "class Solution:\n    def merge(self, intervals):\n        return intervals",
    message: "候选代码 · 已根据题意补全缺行。", editor: { mode: "function", coverage: "partial", template: "" } };
  const camera = history.historyFromEntry({ historyId: "camera", phase: "solved", savedAt: 1, problem: answer, answer,
    editorCollection: { rows } });
  await history.savePhotoHistory({ ...answer, editorRows: rows }, "photo");
  await history.saveDisplayHistory({ ...answer, historyId: "viewer", editorRows: rows }, 2);
  const records = history.useScanHistory().records;
  assert.equal(records.length, 2);
  for (const item of [camera, ...records]) {
    assert.deepEqual(item.sourceRows, rows);
    assert.equal(item.code, answer.code);
    assert.equal(item.message, answer.message);
  }
  const complete = rows.map(({ text }, i) => ({ text, line: i + 1 }));
  await history.saveDisplayHistory({ ...answer, historyId: "viewer", editorRows: complete }, 3);
  assert.deepEqual(history.useScanHistory().records.find(item => item.id === "viewer").sourceRows, complete);
});

test("Markdown escapes embedded fences and keeps both copyable source and gutter offsets", () => {
  const { pdf } = fixture();
  const text = pdf.buildReadCodeMarkdown(solved);
  assert.ok(text.includes("````\n" + solved.code + "\n````"));
  assert.ok(text.includes("37    // ```\n38  \n39  \treturn ++count; "));
  assert.match(text, /查看原始行号/);
  assert.doesNotMatch(text, /收录序号/);
  for (const field of ["summary", "approach", "complexity"]) assert.ok(text.includes(solved[field]));
  assert.doesNotMatch(text, /Python|题面|解题|答案/i);
});

test("unnumbered code retains local numbering and a clean copy of the source across history and exports", async () => {
  const { history, pdf, lines } = fixture();
  const answer = { ...solved, unnumbered: true, firstLine: 1, code: "n++;\n  return n;", approach: "第 2 行返回计数。" };
  const entry = history.historyFromEntry({ historyId: "camera", problem: answer, answer });
  await history.savePhotoHistory(answer, "photo");
  await history.saveDisplayHistory({ ...answer, historyId: "viewer" }, 1);
  for (const record of [entry, ...history.useScanHistory().records]) {
    assert.equal(record.unnumbered, true);
    assert.equal(record.firstLine, 1);
    assert.equal(record.code, answer.code);
  }
  const text = pdf.buildReadCodeMarkdown(entry);
  assert.ok(text.includes("```\n" + answer.code + "\n```"));
  assert.match(text, /查看收录序号/);
  await pdf.buildSessionPdf([entry]);
  assert.ok(lines.includes("原代码（收录序号）"));
  for (const output of [text, lines.join("\n")]) {
    assert.match(output, /第 2 行返回计数。/);
    assert.match(output, /「第 N 行」指收录序号/);
    assert.match(output, /1  n\+\+;\n2    return n;/);
    assert.doesNotMatch(output, /原始行号|原行号|从第 1 行开始/);
  }
});

const captures = [
  { lines: ["// local transcription", "let n = 0;"], numbers: [37, 38], image: "data:image/jpeg;base64,AAAA" },
  { image: "data:image/jpeg;base64,BBBB" },
  { lines: ["return n;"], image: "data:image/jpeg;base64,CCCC" },
];
const draft = {
  ...solved, stitched: true, unnumbered: true, inferredLines: [2, 4], frameCount: 3,
  assumptions: "按前后变量的使用方式补全循环。", code: "let n = 0;\nfor (const x of xs) {\n  n++;\n}\nreturn n;",
};

test("the scanner keeps every capture for review, the paired history keeps only the count and analysis", async () => {
  const { history } = fixture();
  const entry = {
    historyId: "camera", readingCode: true, phase: "collecting", readFrames: captures, frameCount: 3,
    problem: { title: "代码片段", number: "", statement: "" },
  };
  const pending = history.historyFromEntry(entry);
  assert.deepEqual(pending.readFrames, captures);
  assert.equal(pending.frameCount, 3);
  await history.saveDisplayHistory({ ...pending, historyId: "viewer", title: "" }, 1);
  const [preview] = history.useScanHistory().records;
  assert.equal(preview.frameCount, 3);
  assert.equal(preview.readFrames, undefined);
  const local = history.historyFromEntry({ ...entry, phase: "solved", answer: draft });
  await history.saveScanHistory(local, 2);
  await history.savePhotoHistory(draft, "photo");
  await history.saveDisplayHistory({ ...draft, historyId: "viewer", readFrames: captures }, 2);
  const stored = history.useScanHistory().records;
  assert.equal(stored.length, 3);
  for (const record of stored) {
    assert.deepEqual(record.readFrames, record.id === "camera" ? captures : undefined);
    assert.equal(record.firstLine, 1);
    for (const key of ["frameCount", "stitched", "assumptions", "inferredLines", "code"]) {
      assert.deepEqual(record[key], draft[key]);
    }
  }
});

test("AI drafts disclose inferred lines and reasoning without exporting local captures", async () => {
  const { pdf, lines } = fixture();
  const record = { ...draft, readFrames: captures, statementPhoto: captures[0].image };
  await pdf.buildSessionPdf([record]);
  const markdown = pdf.buildReadCodeMarkdown(record);
  assert.ok(markdown.includes("```\n" + draft.code + "\n```"));
  for (const output of [markdown, lines.join("\n")]) {
    assert.match(output, /AI 拼接稿/);
    assert.match(output, /共收录 3 屏/);
    assert.match(output, /推断行号/);
    assert.match(output, /第 2、4 行/);
    assert.match(output, /推断依据/);
    assert.ok(output.includes(record.assumptions));
    assert.match(output, /^1  let n = 0;/m);
    assert.match(output, /^5  return n;/m);
    assert.doesNotMatch(output, /原始行号|实际行号|原代码|原文|收录序号|local transcription|data:image/);
  }
});

test("an AI draft with no line attribution is still explicitly labelled", async () => {
  const { pdf, lines } = fixture();
  const record = { ...draft, inferredLines: [], assumptions: "" };
  await pdf.buildSessionPdf([record]);
  for (const output of [pdf.buildReadCodeMarkdown(record), lines.join("\n")]) {
    assert.match(output, /AI 拼接稿/);
    assert.match(output, /未标出具体行号/);
    assert.match(output, /未提供推断依据/);
  }
});

test("unfinished scans never invent code for gaps in either export", async () => {
  const { pdf, lines } = fixture();
  const pending = { ...solved, phase: "collecting", code: "", sourceRows: sparse };
  await pdf.buildSessionPdf([pending]);
  for (const output of [pdf.buildReadCodeMarkdown(pending), lines.join("\n")]) {
    assert.match(output, /37  if \(x\)\n41    return x;/);
    assert.doesNotMatch(output, /^(38|39|40)\s/m);
    assert.doesNotMatch(output, /Python|题面|解题|答案|题号/i);
  }
});

test("PDF soft wraps and page breaks do not change the original line numbers", async () => {
  const { pdf, lines } = fixture();
  const code = ["x".repeat(240), "", ...Array(90).fill("return x;")].join("\n");
  const result = await pdf.buildSessionPdf([{ ...solved, code }]);
  assert.equal(result.type, "application/pdf");
  assert.ok(lines.includes("原代码（续）"));
  assert.doesNotMatch(lines.join("\n"), /收录序号/);
  for (const field of ["summary", "approach", "complexity"]) assert.ok(lines.includes(solved[field]));
  const numbered = lines.filter(line => /^\s*\d+  /.test(line));
  assert.deepEqual(numbered.map(line => Number.parseInt(line)), Array.from({ length: 92 }, (_, i) => i + 37));
  assert.doesNotMatch(lines.join("\n"), /Python|题面|解题|答案|题号/i);
});

test("mixed PDF keeps the existing algorithm and choice sections", async () => {
  const { pdf, lines } = fixture();
  const normal = { ...solved, readingCode: false, statement: "输入整数。", code: "print(1)" };
  const choice = { ...normal, kind: "single_choice", code: "", selectedOptions: ["A"] };
  await pdf.buildSessionPdf([solved, normal, choice]);
  for (const label of ["扫描记录", "原代码", "Python 3 答案", "选项解析", "A"]) assert.ok(lines.includes(label), label);
});
