/* eslint-disable @typescript-eslint/no-require-imports -- The offline runner is a CommonJS entry point. */
const assert = require("node:assert/strict");
const { existsSync, readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { dirname, resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Run the real route modules without starting the app or a Workers runtime.
const modules = new Map();
function loadAppModule(path) {
  if (modules.has(path)) return modules.get(path).exports;
  const record = { exports: {} };
  modules.set(path, record);
  const requireDependency = createRequire(path);
  const source = readFileSync(path, "utf8");
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, jsx: ts.JsxEmit.ReactJSX },
    fileName: path,
  });
  const load = (dependency) => {
    if (!dependency.startsWith(".")) return requireDependency(dependency);
    if (dependency.endsWith(".css")) return {};
    const base = resolve(dirname(path), dependency);
    return loadAppModule(existsSync(base + ".ts") ? base + ".ts" : base + ".tsx");
  };
  new Function("require", "module", "exports", outputText)(load, record, record.exports);
  return record.exports;
}

const appModule = (path) => loadAppModule(resolve(__dirname, "../app", path));
const { POST: detect } = appModule("api/detect/route.ts");
const { POST: combine } = appModule("api/combine-recognized/route.ts");
const { POST: solve } = appModule("api/solve-recognized/route.ts");
const { POST: solvePhoto } = appModule("api/solve/route.ts");
const { mergeStatementTranscript, finalizeStatementTranscript } = appModule("question-collection.ts");
const { startEditorCollection, collectEditorPage, editorTemplate, editorCoverage } = appModule("editor-collection.ts");
const key = "sk-test-placeholder";
const site = "https://algorithm-camera.test";
const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1ioAAAAASUVORK5CYII=";

function modelResponse(report) {
  return Response.json({
    status: "completed",
    output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify(report) }] }],
  });
}

async function scan(part, reports) {
  const calls = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    calls.push({ url, init, body: JSON.parse(init.body) });
    assert.ok(calls.length <= reports.length, "unexpected extra OCR call");
    const report = reports[calls.length - 1];
    return report instanceof Response ? report : modelResponse(report);
  };
  try {
    const photo = new FormData();
    photo.set("photo", new Blob([Buffer.from(png, "base64")], { type: "image/png" }), "camera.png");
    const response = await detect(new Request(site + "/api/detect?part=" + part, {
      method: "POST", headers: { "x-openai-key": key }, body: photo,
    }));
    assert.equal(calls.length, 1);
    for (const { url, init, body } of calls) {
      assert.equal(url, "https://api.openai.com/v1/responses");
      assert.equal(init.headers.Authorization, "Bearer " + key);
      assert.equal(body.store, false);
      assert.equal(body.model, "gpt-4.1-mini");
      assert.deepEqual(body.input, [{ role: "user", content: [
        { type: "input_text", text: "请识别这张题目照片。" },
        { type: "input_image", image_url: "data:image/png;base64," + png, detail: "high" },
      ] }]);
      assert.equal(body.text.format.name, part.includes("-review") ? "conflict_strips" : part === "editor" ? "editor_page_transcript" : "literal_question_page");
    }
    return { status: response.status, body: await response.json() };
  } finally {
    globalThis.fetch = originalFetch;
  }
}

function statementReport(statement, overrides = {}) {
  return {
    status: "detected", kind: "algorithm", number: "BISHI4", title: "BISHI4 【模板】集合操作",
    options: [], statement, continuation: "none", pageEnd: true, ...overrides,
  };
}

async function readStatement(statement, overrides = {}) {
  const { status, body } = await scan("statement", [
    statementReport(statement, overrides),
  ]);
  assert.equal(status, 200);
  return body;
}

const intro = [
  "描述",
  "维护一个整数集合。每次操作后集合仍然有序。",
  "操作 1：向集合插入一个整数 x。",
  "操作 2：如果整数 x 不在集合中，则忽略此次操作。",
  "操作 3：判断整数 x 是否在集合中。",
  "操作 4：输出当前集合的大小。",
].join("\n");
const input = "输入描述：\n第一行输入整数 n（1 ≤ n ≤ 10^5）。\n接下来有 n 行操作。";
const output = "输出描述：\n每项查询的结果占一行。";
const sample = "示例1\n输入：\n4\n1 4\n1 4\n3 4\n4\n输出：\nYES\n1";
const statement = [intro, input, output, sample].join("\n\n");

test("statement capture accepts equivalent printed IDs and preserves the original text", async () => {
  for (const [title, number, expected] of [
    ["BISHI1 【模板】序列操作", "1", "BISHI1"],
    ["ＢＩＳＨＩ－００１ 【模板】序列操作", "题号：bishi_1", "BISHI1"],
    ["BISHI 01 【模板】序列操作", "第 １ 题", "BISHI1"],
    ["bishi1【模板】序列操作", "#001", "BISHI1"],
    ["第 1 题 序列操作", "BISHI1", "1"],
    ["#001 序列操作", "", "1"],
    ["BISHI1 序列操作", "看不清", "BISHI1"],
    ["3.14 的近似值", "7", ""],
  ]) {
    const result = await readStatement(statement, { title, number });
    assert.equal(result.status, "detected", title + " / " + number);
    assert.equal(result.number, expected);
    assert.equal(result.title, title);
    assert.equal(result.statement, statement);
  }
});

test("statement capture rejects a different serial or explicit namespace and shows both readings", async () => {
  for (const number of ["11", "LC1", "BISHI2"]) {
    const result = await readStatement(statement, { title: "BISHI1 序列操作", number });
    assert.equal(result.status, "unreadable");
    assert.equal(result.identity, "");
    assert.ok(result.message.includes("「BISHI1」") && result.message.includes("「" + number + "」"));
  }
});

test("separate photographs match equivalent full IDs but retain the title and namespace checks", () => {
  const { sameQuestionHeading } = appModule("question-collection.ts");
  const original = { number: "BISHI-01", title: "BISHI-01 序列操作" };
  assert.ok(sameQuestionHeading(original, { number: "BISHI1", title: "bishi1 序列操作" }));
  for (const [number, title] of [["LC1", "LC1 序列操作"], ["1", "1. 序列操作"], ["BISHI1", "BISHI1 集合操作"]]) {
    assert.equal(sameQuestionHeading(original, { number, title }), false);
  }
});

test("indent guides preserve source text and use four-column tab stops", () => {
  const { createElement } = require("react");
  const { renderToStaticMarkup } = require("react-dom/server");
  const GuidedCode = appModule("guided-code.tsx").default;
  const text = "def f():\r\n    if x:\r\n  \t    for v in xs:\r\n\t\t\tuse(v)\r\n  # partial\r\n";
  const markup = renderToStaticMarkup(createElement(GuidedCode, { text }));
  assert.deepEqual([...markup.matchAll(/background-size:(\d+)ch/g)].map(match => Number(match[1])), [4, 8, 12]);
  assert.equal(markup.replace(/<[^>]+>/g, ""), text);
});

test("both solve routes prefer three levels and serve deeper solutions with an accurate notice", async t => {
  const normal = "def first(xs):\n    for x in xs:\n        if x > 0:\n            return x\n    return 0";
  const deep = normal.replace("            return x", "            if x:\n                return x");
  const question = { title: "首个正数", number: "", statement: "返回第一个正数，若无则返回零。", kind: "algorithm",
    template: "def first(xs):\n    pass", editor: { mode: "function", coverage: "complete" }, options: [], summary: "" };
  const report = { ...question, status: "solved", selectedOptions: [], editorMode: "function", editorCoverage: "complete",
    summary: "查找正数。", approach: "从左到右遍历。", complexity: "O(n)", message: "" };
  for (const photo of [false, true]) {
    await t.test(photo ? "photo" : "recognized", async t => {
      const calls = [];
      t.mock.method(globalThis, "fetch", async (_url, init) => {
        const call = JSON.parse(init.body);
        calls.push(call);
        assert.equal(call.model, "gpt-6.2-astra");
        const format = call.text.format;
        assert.equal(format.strict, true);
        assert.deepEqual(format.schema.properties.code, { type: "string" });
        assert.match(call.instructions, /优先采用不超过 3 层/);
        return modelResponse({ ...report, code: deep });
      });
      const form = new FormData();
      form.set("photo", new Blob([Buffer.from(png, "base64")], { type: "image/png" }), "camera.png");
      const headers = new Headers({ "x-openai-key": key });
      if (!photo) headers.set("content-type", "application/json");
      const path = photo ? "/api/solve" : "/api/solve-recognized";
      const request = new Request(site + path, { method: "POST", headers, body: photo ? form : JSON.stringify(question) });
      const response = await (photo ? solvePhoto : solve)(request);
      const result = await response.json();
      assert.equal(response.status, 200, result.error);
      assert.equal(result.status, "solved");
      assert.match(result.message, /第 5 行达到 4 层/);
      assert.equal(result.code, deep);
      assert.equal(calls.length, 1);
    });
  }
});

test("a four-level template is returned intact with its original advisory and the depth notice", async t => {
  const template = "def f(x):\n\tif x:\n\t\tif x > 1:\n\t\t\tif x > 2:\n\t\t\t\treturn x\n\treturn 0";
  const question = { title: "阈值", number: "", kind: "algorithm", options: [], summary: "阈值。",
    statement: "大于二时返回原值，否则返回零。", template, editor: { mode: "function", coverage: "complete" } };
  t.mock.method(globalThis, "fetch", async () => {
    return modelResponse({ ...question, status: "solved", approach: "逐级判断。", complexity: "O(1)",
      selectedOptions: [], message: "沿用题目模板。", code: template });
  });
  const response = await solve(new Request(site + "/api/solve-recognized", {
    method: "POST", headers: { "content-type": "application/json", "x-openai-key": key }, body: JSON.stringify(question),
  }));
  assert.equal(response.status, 200);
  const result = await response.json();
  assert.equal(result.code, template);
  assert.match(result.message, /第 5 行达到 4 层[\s\S]*沿用题目模板。/);
});

test("indentation notices ignore literal contents and comments, and identify the deepest real line", () => {
  const { pythonIndentNotice } = appModule("python-template-guard.ts");
  assert.equal(pythonIndentNotice('s = """\n                    data\n"""\n                # comment'), "");
  assert.equal(pythonIndentNotice("def f(x):\n    for y in x:\n        if y:\n            return y"), "");
  assert.match(pythonIndentNotice("def f(x):\n  for y in x:\n    if y:\n      if y > 2:\n        return y"), /第 5 行达到 4 层/);
  assert.match(pythonIndentNotice("x = (\r\n                1 +\r\n                    2\r\n)"), /第 3 行达到 5 层/);
});

test("display shows the depth note and the complete copyable answer together", () => {
  const { createElement } = require("react");
  const { renderToStaticMarkup } = require("react-dom/server");
  const CapturePanes = appModule("capture-panes.tsx").default;
  const answer = "def f(xs):\n    for x in xs:\n        if x:\n            if x.valid:\n                return x";
  const render = props => renderToStaticMarkup(createElement(CapturePanes, props));
  const html = render({ answer, onCopy() {} });
  assert.match(html, /第 5 行达到 4 层/);
  assert.match(html, /复制代码/);
  assert.equal(html.match(/<code[^>]*>([\s\S]*?)<\/code>/)[1].replace(/<[^>]+>/g, ""), answer);
  assert.doesNotMatch(render({ answer: "print(1)" }), /缩进提示/);
  assert.doesNotMatch(render({ answer: "A", choice: true }), /缩进提示/);
});

test("the two answer pages preserve physical lines and Python colors through the page break", () => {
  const { createElement } = require("react");
  const { renderToStaticMarkup } = require("react-dom/server");
  const CapturePanes = appModule("capture-panes.tsx").default;
  const { highlightPythonLines } = appModule("python-highlighting.ts");
  const source = 'def locate(x):\r\n\tpos = bisect.bisect_left(values, x)\r\n\tnote = """start\r\n# still a string\r\nend"""\r\n\treturn 1  # done';
  const lines = highlightPythonLines(source);
  assert.equal(lines.map(line => line.tokens.map(token => token.text).join("") + line.ending).join(""), source);
  assert.deepEqual(lines[3].tokens, [{ text: "# still a string", kind: "string" }]);
  const render = props => renderToStaticMarkup(createElement(CapturePanes, { statement: "本题的题面", ...props }));
  const html = render({ stage: "solved", answer: source });
  assert.equal((html.match(/class="answer-page"/g) || []).length, 2);
  assert.equal((html.match(/data-line="/g) || []).length, lines.length);
  assert.equal(html.match(/<code[^>]*>([\s\S]*?)<\/code>/)[1].replace(/<[^>]*>/g, "").replace(/&quot;/g, '"'), source);
  for (const kind of ["function", "keyword", "number", "comment", "operator", "string"]) {
    assert.ok(html.includes('data-token="' + kind + '"'), kind);
  }
  assert.doesNotMatch(html, /本题的题面/);
  assert.doesNotMatch(render({ stage: "editor" }), /本题的题面/);
  assert.doesNotMatch(render({ stage: "solving" }), /本题的题面/);
  assert.match(render({ stage: "statement" }), /本题的题面/);
});

test("BISHI13 can recover with a shallow modular solution and the captured stdin loop", async t => {
  const question = { title: "BISHI13 九倍平方数", number: "BISHI13", kind: "algorithm", options: [], summary: "",
    statement: "每个数字可平方至多一位数，判断能否被 9 整除。输入描述：首行为组数，接下来每行一个数字串。输出描述：YES 或 NO。",
    template: "import sys\nfor line in sys.stdin:\n    a = line.split()", editor: { mode: "acm", coverage: "complete" } };
  const alternative = [
    "import sys",
    "",
    "def good(digits):",
    "    digit_sum = sum(map(int, digits))",
    "    target = (-5 * digit_sum) % 9",
    "    twos = digits.count(\"2\")",
    "    for used_threes in range(min(digits.count(\"3\"), 2) + 1):",
    "        if (target - 3 * used_threes) % 9 <= twos:",
    "            return True",
    "    return False",
    "",
    "sys.stdin.readline()",
    "for line in sys.stdin:",
    "    a = line.split()",
    "    print(\"YES\" if good(a[0]) else \"NO\")",
  ].join("\n");
  const compact = alternative.replace("sum(map(int, digits))", "sum(int(d) for d in digits)");
  let attempts = 0;
  t.mock.method(globalThis, "fetch", async () => modelResponse({ ...question, status: "solved", selectedOptions: [],
    summary: "判断能否使数位和被 9 整除。", approach: "计算数位和的余数。", complexity: "O(n)", message: "", code: ++attempts === 3 ? alternative : compact }));
  const response = await solve(new Request(site + "/api/solve-recognized", {
    method: "POST", headers: { "content-type": "application/json", "x-openai-key": key }, body: JSON.stringify(question),
  }));
  const result = await response.json();
  assert.equal(response.status, 200, result.error);
  assert.equal(attempts, 3);
  assert.equal(result.code, alternative);
});

test("scanned overlap, OCR rewrapping, and repeated sample rows preserve the full original", async () => {
  const initialText = intro + "\n\n" + input;
  const initial = await readStatement(initialText,
    { status: "partial", continuation: "after", pageEnd: false });
  assert.equal(initial.status, "partial");
  assert.equal(initial.statement, initialText);

  const secondText = [input, output, sample].join("\n\n");
  const second = await readStatement(secondText, {
    status: "partial", continuation: "before", number: "", title: "",
  });
  assert.equal(second.statement, secondText);
  assert.equal(second.pageEnd, true);
  const merged = mergeStatementTranscript(initial.statement, second.statement);
  const compactSpacing = (text) => text.replace(/\n{2,}/g, "\n");
  assert.equal(compactSpacing(finalizeStatementTranscript(merged)), compactSpacing(statement));
  assert.equal(finalizeStatementTranscript(mergeStatementTranscript(merged, initial.statement)), finalizeStatementTranscript(merged));

  // Existing scanner tabs use the compatibility merge route. It must also stay offline.
  const originalFetch = globalThis.fetch;
  let outboundCalls = 0;
  globalThis.fetch = () => {
    outboundCalls++;
    throw new Error("statement combination must never make a model request");
  };
  try {
    const response = await combine(new Request(site + "/api/combine-recognized?part=statement", {
      method: "POST", headers: { "content-type": "application/json", "x-openai-key": key },
      body: JSON.stringify({ fragments: [initial, second, initial] }),
    }));
    assert.equal(response.status, 200);
    assert.equal(compactSpacing((await response.json()).statement), compactSpacing(statement));
    assert.equal(outboundCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

const { statementConflicts, applyStatementChoices, editorConflicts, chooseConflicts } = appModule("capture-conflicts.ts");

test("only conflicting sentences and sample positions need review, with repeated data preserved", async () => {
  const next = statement.replace("n ≤ 10^5", "n ≤ 10^6").replace("1 4\n1 4", "1 4\n4 4") + "\n\n说明：新增条件。";
  const boxes = next.split("\n").filter(s => s.trim()).map((_,i) => "20," + (10 + 20*i) + ",480," + (24 + 20*i));
  const changes = statementConflicts(statement, next, boxes);
  assert.equal(changes.length, 2);
  assert.deepEqual(changes.map(c => c.incoming), ["第一行输入整数 n（1 ≤ n ≤ 10^6）。", "4 4"]);
  const cache = new Map();
  let requests = 0;
  const review = async pending => {
    requests++;
    assert.deepEqual(pending.map(c => c.box), changes.map(c => c.box));
    return [{ slot: 1, line: 0, text: changes[0].incoming }, { slot: 2, line: 0, text: changes[1].old }];
  };
  const accepted = await chooseConflicts("Q", changes, cache, review);
  const patched = applyStatementChoices(statement, next, changes, accepted);
  const result = mergeStatementTranscript(patched.current, patched.frame);
  assert.match(result, /10\^6/);
  assert.match(result, /1 4\n1 4/);
  assert.match(result, /新增条件/);
  assert.doesNotMatch(result, /4 4/);
  await chooseConflicts("Q", statementConflicts(result, next, boxes), cache, review);
  await chooseConflicts("Q", statementConflicts(result, result, boxes), cache, review);
  assert.equal(requests, 1);
});

test("a single scan preserves original whitespace and returns an upstream failure without retrying", async () => {
  const captured = intro + "\n\n示例1\n输入：\n4\n * *  \n\n**\n输出：\nYES\n";
  assert.equal((await readStatement(captured)).statement, captured);
  const failed = await scan("statement", [Response.json({ error: { code: "rate_limit_exceeded" } }, { status: 429 })]);
  assert.equal(failed.status, 429);
  assert.ok(!failed.body.statement);
});

test("a complete choice question takes one read", async () => {
  const choices = { title: "12. 单选题", number: "12", kind: "single_choice",
    options: [{ label: "A", text: "大于 3" }, { label: "B", text: "小于 3" }] };
  const accepted = await scan("statement", [statementReport("满足条件的数应符合哪项要求？", choices)]);
  assert.equal(accepted.body.status, "detected");
  assert.deepEqual(accepted.body.options, choices.options);
});

test("focused API reads one sheet and returns only slot-indexed observations", async () => {
  const items = [{ slot: 1, line: 12, text: "    return n" }];
  const { body } = await scan("editor-review&n=1", [{ status: "read", kind: "algorithm", options: [], items }]);
  assert.deepEqual(body, { items });
});

const row = (line, text, gutterY, codeY = text ? gutterY : -1) => ({ line, text, gutterY, codeY });

function editorReport(editorRows, overrides = {}) {
  return {
    status: "visible", kind: "algorithm", options: [], message: "", editorMode: "acm",
    editorCoverage: "partial", editorFirstLine: editorRows[0].line, editorLastLine: editorRows.at(-1).line,
    editorAtEnd: false, editorRows, ...overrides,
  };
}

test("editor uses the printed line numbers and reviews only changed rows", async () => {
  const reader = page => scan("editor", [editorReport(page)]);
  const first = (await reader([row(4, "    pass", 100), row(5, "", 120), row(6, "main()", 140)])).body;
  const second = (await reader([row(4, "    return 1", 100), row(5, "", 120), row(6, "main()", 140),
    row(7, "# end", 160), row(8, "wrong position", 180, 200)])).body;
  assert.deepEqual(second.rows.map(r => r.line), [4, 5, 6, 7]);
  const conflicts = editorConflicts(first.rows, second.rows);
  assert.deepEqual(conflicts.map(c => c.line), [4]);
  let requests = 0;
  const review = async items => { requests++; return [{ slot: 1, line: 4, text: items[0].incoming }]; };
  const cache = new Map();
  assert.equal((await chooseConflicts("Q", [], cache, review)).size, 0);
  assert.equal((await chooseConflicts("Q", conflicts, cache, review)).size, 1);
  assert.equal((await chooseConflicts("Q", conflicts, cache, review)).size, 1);
  assert.equal(requests, 1);
  const mismatch = await chooseConflicts("other", conflicts, cache, async () => [{ slot: 1, line: 3, text: "    return 1" }]);
  assert.equal(mismatch.size, 0);
});

test("a later frame cannot overwrite accepted statement blocks or existing editor rows", async () => {
  const laterText = statement.replace("判断整数 x 是否在集合中", "查询集合中第 x 小的元素")
    .replace("1 4\n1 4", "1 4\n4 4");
  const past = await readStatement(statement);
  const later = await readStatement(laterText);
  assert.equal(later.statement, laterText);
  assert.equal(finalizeStatementTranscript(mergeStatementTranscript(past.statement, later.statement)), past.statement);

  const original = editorReport([
    row(1, "def main():", 100), row(2, "    print(1)", 120), row(3, "", 140), row(4, "main()", 160),
  ], { editorAtEnd: true });
  const misread = editorReport([
    row(1, "def main():", 100), row(2, "    print(7)", 120),
    row(3, "    print(1)", 140), row(4, "main()", 160),
  ], { editorAtEnd: true });
  const first = (await scan("editor", [original])).body;
  const second = (await scan("editor", [misread])).body;
  const collected = collectEditorPage(startEditorCollection(), first);
  const reviewed = collectEditorPage(collected, second);
  assert.deepEqual(reviewed.rows, collected.rows);
  assert.equal(editorTemplate(reviewed), "def main():\n    print(1)\n\nmain()");
  assert.equal(editorCoverage(reviewed, false), "complete");
});

test("the solver preserves source text and template code outside marked placeholders", async () => {
  const template = "def answer(n):\n    # TODO: implement\n    pass\n\n\ndef main():\n    print(answer(int(input())))\n\nmain()";
  const answer = template.replace("    # TODO: implement\n    pass", "    return n + 1");
  const rewritten = answer.replace("    print(answer(int(input())))", "    n = int(input())\n    print(answer(n))");
  const question = {
    title: "BISHI6 【模板】加一", number: "BISHI6", kind: "algorithm",
    statement: "输入一个整数 n，输出 n + 1。", summary: "", options: [], template,
    editor: { mode: "acm", coverage: "complete" },
  };
  const report = {
    ...question, status: "solved", selectedOptions: [], summary: "读取整数并加一",
    statement: "生成答案时重复写入的题面。", approach: "加一。", complexity: "O(1)", message: "",
  };
  const calls = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (_url, init) => {
    calls.push(JSON.parse(init.body));
    assert.ok(calls.length <= 2);
    return modelResponse({ ...report, code: calls.length === 1 ? rewritten : answer });
  };
  try {
    const response = await solve(new Request(site + "/api/solve-recognized", {
      method: "POST", headers: { "content-type": "application/json", "x-openai-key": key },
      body: JSON.stringify(question),
    }));
    const result = await response.json();
    assert.equal(response.status, 200, result.message);
    assert.equal(calls.length, 2);
    assert.match(calls[1].instructions, /保留模板已有代码/);
    assert.equal(result.status, "solved");
    assert.equal(result.statement, question.statement);
    assert.equal(result.editor.template, template);
    assert.equal(result.code, answer);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

