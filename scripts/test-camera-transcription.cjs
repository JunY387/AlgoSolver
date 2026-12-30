/* eslint-disable @typescript-eslint/no-require-imports -- The offline runner is a CommonJS entry point. */
const assert = require("node:assert/strict");
const { existsSync, readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { dirname, resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
const { createElement } = require("react");
const { renderToStaticMarkup } = require("react-dom/server");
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
      if (part === "editor&mode=read") {
        assert.match(body.instructions, /屏幕共享、只读源码/);
        assert.doesNotMatch(body.instructions, /忽略预览、控制台、普通代码块/);
      }
      assert.deepEqual(body.input, [{ role: "user", content: [
        { type: "input_text", text: "请识别这张题目照片。" },
        { type: "input_image", image_url: "data:image/png;base64," + png, detail: "high" },
      ] }]);
      assert.equal(body.text.format.name, part.includes("-review") ? "conflict_strips" : part.startsWith("editor") ? "editor_page_transcript" : "literal_question_page");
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
    editorRows: [row(1, "def first(xs):", 100), row(2, "    pass", 124)], editorFirstLine: 1, editorLastLine: 2, editorAtEnd: true,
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
        assert.match(call.instructions, /根据这版实际实现用第一人称/);
        assert.match(call.instructions, /不在 code 里添加讲解或复杂度/);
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
      assert.equal(result.approach, report.approach);
      assert.equal(result.complexity, report.complexity);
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

test("spoken explanation is opt-in and never changes the rendered or copied source", () => {
  const CapturePanes = appModule("capture-panes.tsx").default;
  const AnswerPanel = appModule("display/answer-panel.tsx").default;
  const code = "def f(xs):\n    return len(xs)";
  const analysis = { title: "长度", approach: "我直接读取数组长度。", complexity: "用时 O(1)，额外空间 O(1)。" };
  const render = props => renderToStaticMarkup(createElement(CapturePanes, { stage: "solved", answer: code, ...props }));
  for (const html of [render({ analysis, onCopy() {} }),
    renderToStaticMarkup(createElement(AnswerPanel, { code, analysis, onCopy() {}, onReadLine() {} }))]) {
    assert.match(html, /打开分析/);
    assert.match(html, /复制代码/);
    assert.doesNotMatch(html, /我直接读取|额外空间|返回代码|<dialog/);
    assert.equal(html.match(/<code[^>]*>([\s\S]*?)<\/code>/)[1].replace(/<[^>]+>/g, ""), code);
  }
  const warning = render({ analysis: { ...analysis, message: "候选代码 · 请核对原模板。" }, onCopy() {} });
  assert.match(warning, /候选代码 · 请核对原模板。/);
  assert.match(warning, /打开分析/);
  assert.equal(warning.match(/<code[^>]*>([\s\S]*?)<\/code>/)[1].replace(/<[^>]+>/g, ""), code);
  assert.doesNotMatch(render({ analysis: { approach: "  " } }), /打开分析/);
  assert.doesNotMatch(render({ choice: true, answer: "A", analysis }), /打开分析/);
  assert.doesNotMatch(render({ stage: "solving", analysis }), /打开分析/);
});

test("the two answer pages preserve physical lines and Python colors through the page break", () => {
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

test("reading a reconstructed snippet exposes inferred lines, original pages and a separate copy action", () => {
  const ReadCodeResult = appModule("read-code-result.tsx").default;
  const html = renderToStaticMarkup(createElement(ReadCodeResult, {
    code: "if n < 0:\n    return 0", firstLine: 1,
    analysis: { title: "判断负数", approach: "第 2 行提前返回。", stitched: true, inferredLines: [2], frameCount: 2,
      assumptions: "根据调用方推测。", readFrames: [{lines:["if n < 0:"]}, {lines:["print(result)"]}] },
  }));
  assert.match(html, /查看拼接稿/);
  assert.match(html, /查看原屏/);
  assert.match(html, /根据调用方推测/);
  assert.match(html, /data-line="2" data-inferred="true"/);
  assert.doesNotMatch(html, /复制原代码|查看原代码/);
});

test("read mode accepts a numbered shared source excerpt and shows its original range and analysis", async () => {
  const rows = [row(37, "const first = (xs) => {", 100), row(38, "  return xs[0];", 124), row(39, "};", 148)];
  const { body } = await scan("editor&mode=read", [editorReport(rows)]);
  assert.equal(body.firstLine, 37);
  assert.deepEqual(body.rows, rows);
  const CapturePanes = appModule("capture-panes.tsx").default;
  const render = props => renderToStaticMarkup(createElement(CapturePanes, { readingCode: true, firstLine: 37, ...props }));
  const preview = render({rows: body.rows});
  assert.match(preview, /第 37–39 行/);
  assert.doesNotMatch(preview, /待补拍|等待收录题面|解题/);
  const analysis = {title:"取首元素", summary:"按下标访问", approach:"第 38 行返回首元素。", complexity:"O(1)"};
  const html = render({analysis, answer: rows.map(item => item.text).join("\n")});
  assert.match(html, /查看原代码/);
  assert.match(html, /查看原代码第 38 行/);
  assert.match(html, /按下标访问/);
  assert.match(html, /代码逻辑/);
  assert.doesNotMatch(html, /Python|打开分析|解题思路/);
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

test("editor capture tracks a cropped last numbered line and rejects missing printed bounds", async () => {
  const rows = [row(1, "def f():", 100), row(2, "    pass", 120)];
  const clipped = (await scan("editor", [editorReport(rows, { editorLastLine: 3, editorAtEnd: true })])).body;
  assert.equal(clipped.lastLine, 3);
  const glare = (await scan("editor", [editorReport(rows, {
    status: "unreadable", editorRows: [], editorFirstLine: 3, editorLastLine: 7,
  })])).body;
  assert.deepEqual([glare.firstLine, glare.lastLine, glare.rows], [3, 7, []]);
  assert.equal(clipped.atEnd, false);
  assert.equal(editorCoverage(collectEditorPage(startEditorCollection(), clipped), true), "partial");
  const invalid = (await scan("editor", [editorReport(rows, { editorFirstLine: 0, editorLastLine: 0 })])).body;
  assert.equal(invalid.status, "unreadable");
  assert.deepEqual(invalid.rows, []);
});

test("an uncertain camera reading keeps any legible statement and aligned rows for force solve", async () => {
  const fragment = await readStatement("合并所有重叠区间", { status: "unreadable" });
  assert.equal(fragment.status, "partial");
  assert.equal(fragment.statement, "合并所有重叠区间");
  assert.match(fragment.message, /强制解题/);
  assert.equal((await readStatement("", { status: "unreadable" })).status, "unreadable");
  const report = editorReport([row(1, "class Solution:", 100)], { status: "unreadable", editorLastLine: 3 });
  const { body } = await scan("editor", [report]);
  assert.equal(body.status, "visible");
  assert.equal(body.rows.length, 1);
  assert.equal(body.lastLine, 3);
  assert.equal(body.atEnd, false);
});

test("photo solve keeps the answer but only credits real aligned editor rows", async t => {
  let editor = {};
  const code = "def size(xs):\n    return len(xs)";
  t.mock.method(globalThis, "fetch", async () => modelResponse({
    status: "solved", kind: "algorithm", options: [], selectedOptions: [], title: "Length",
    statement: "Return the length.", summary: "求长度。", approach: "读取长度。", complexity: "O(1)", message: "",
    code, template: "def size(xs):\n    pass", editorMode: "function", editorCoverage: "complete",
    editorFirstLine: 1, editorLastLine: 2, editorAtEnd: true, editorRows: [], ...editor,
  }));
  const submit = async () => {
    const body = new FormData();
    body.set("photo", new Blob([Buffer.from(png, "base64")], { type: "image/png" }), "frame.png");
    const response = await solvePhoto(new Request(site + "/api/solve", {
      method: "POST", headers: { "x-openai-key": key }, body,
    }));
    return response.json();
  };
  const uncertain = await submit();
  assert.equal(uncertain.status, "solved");
  assert.equal(uncertain.code, code);
  assert.equal(uncertain.editor.coverage, "partial");
  assert.equal(uncertain.editor.template, "");
  assert.deepEqual(uncertain.editorRows, []);
  assert.match(uncertain.message, /推断/);
  editor = { editorRows: [row(1, "def size(xs):", 100), row(2, "    pass", 120, 210)] };
  const clipped = await submit();
  assert.equal(clipped.code, code);
  assert.deepEqual(clipped.editorRows, [{ line: 1, text: "def size(xs):" }]);
  assert.equal(clipped.editor.template, "");
  editor = { template: "", editorMode: "unknown", editorCoverage: "not_visible",
    editorFirstLine: 0, editorLastLine: 0, editorAtEnd: false };
  assert.equal((await submit()).status, "solved");
});

test("a partial legacy editor no longer blocks an ACM answer", async t => {
  const code = "import sys\nprint(int(sys.stdin.readline()) + 1)";
  const { response, result } = await submitEntry(t, [code], {
    title: "Input", kind: "algorithm", options: [], summary: "", statement: "Read an integer, print the next one.",
    editor: { mode: "acm", coverage: "partial" }, template: "import sys", allowPartial: true,
  });
  assert.equal(response.status, 200);
  assert.equal(result.status, "solved");
  assert.equal(result.code, code);
  assert.equal(result.editor.template, "import sys");
  assert.match(result.message, /推断/);
});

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

const entryQuestion = {
  title: "两数之和", number: "", kind: "algorithm", options: [], summary: "",
  statement: "给定整数数组 nums 和整数 target，返回相加等于 target 的两个不同下标。",
  template: "class Solution:\n    def twoSum(self, nums: list[int], target: int) -> list[int]:",
  editor: { mode: "function", coverage: "complete" },
};
const methodBody = [
  "seen = {}",
  "for i, n in enumerate(nums):",
  "    if target - n in seen:",
  "        return [seen[target - n], i]",
  "    seen[n] = i",
  "return []",
];
const filledEntry = [entryQuestion.template, ...methodBody.map(line => "        " + line)].join("\n");

async function submitEntry(t, candidates, question = entryQuestion) {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (_url, init) => {
    const candidate = candidates[calls.length];
    calls.push(JSON.parse(init.body));
    assert.ok(candidate, "unexpected extra attempt");
    if (candidate instanceof Response) return candidate;
    return modelResponse({ ...question, selectedOptions: [], status: "solved", summary: "查找下标。",
      statement: "不应覆盖收录的题面", approach: "使用哈希表。", complexity: "O(n)", message: "",
      ...(typeof candidate === "string" ? { code: candidate } : candidate) });
  });
  const response = await solve(new Request(site + "/api/solve-recognized", {
    method: "POST", headers: { "content-type": "application/json", "x-openai-key": key }, body: JSON.stringify(question),
  }));
  return { response, result: await response.json(), calls };
}

const mergeQuestion = {
  ...entryQuestion, title: "合并区间", statement: "合并 intervals 中所有重叠的闭区间，返回合并后的结果。",
  template: [
    "class Solution:",
    "    def merge(self, intervals: List[List[int]]) -> List[List[int]]:",
    "        if len(intervals) <= 1:",
    "            return",
    "        lst = []",
    "        for item in intervals:",
    "        for item in intervals:",
  ].join("\n"),
};
const mergeCode = [
  ...mergeQuestion.template.split("\n").slice(0, 3),
  "            return intervals",
  "        lst = []",
  "        for start, end in sorted(intervals):",
  "            if lst and start <= lst[-1][1]:",
  "                lst[-1][1] = max(lst[-1][1], end)",
  "            else:",
  "                lst.append([start, end])",
  "        return lst",
].join("\n");

test("force solve repairs the recorded early return and duplicate loops in a separate answer", async t => {
  const question = { ...mergeQuestion, forceSolve: true };
  const { calls, result, response } = await submitEntry(t, [mergeCode], question);
  assert.equal(response.status, 200);
  assert.equal(calls.length, 1);
  assert.equal(JSON.parse(calls[0].input[0].content[0].text).forceSolve, true);
  assert.deepEqual(calls[0].text.format.schema.properties.status.enum, ["solved"]);
  assert.deepEqual(calls[0].text.format.schema.properties.kind.enum, ["algorithm"]);
  assert.match(calls[0].instructions, /强制解题/);
  assert.match(calls[0].instructions, /主动修正/);
  assert.doesNotMatch(calls[0].instructions, /已有实现与题意确有冲突.*返回 unreadable/);
  assert.equal(result.editor.template, mergeQuestion.template);
  assert.equal(result.statement, mergeQuestion.statement);
  assert.equal(result.code, mergeCode);
  assert.match(result.message, /修正/);
});

test("force solve repairs a model answer which copied the dangling loop from the camera", async t => {
  const { calls, result } = await submitEntry(t, [mergeQuestion.template, mergeCode],
    { ...mergeQuestion, forceSolve: true });
  assert.equal(calls.length, 2);
  assert.match(calls[1].instructions, /第 6 行之后缺少语句块/);
  assert.equal(result.editor.template, mergeQuestion.template);
  assert.equal(result.code, mergeCode);
  assert.match(result.message, /修正/);
});

test("an unreadable answer is automatically retried with the original scan and a code requirement", async t => {
  const rejected = { status: "unreadable", code: "", message: "分支返回 None，请补拍函数末尾。" };
  const { calls, result } = await submitEntry(t, [rejected, mergeCode], mergeQuestion);
  assert.equal(calls.length, 2);
  assert.equal(JSON.parse(calls[1].input[0].content[0].text).template, mergeQuestion.template);
  assert.deepEqual(calls[1].text.format.schema.properties.status.enum, ["solved"]);
  assert.match(calls[1].instructions, /强制解题/);
  assert.equal(result.code, mergeCode);
  assert.equal(result.editor.template, mergeQuestion.template);
  assert.doesNotMatch(result.message, /补拍/);
  assert.match(result.message, /修正/);
});

test("force solve retains a sound template exactly, without unnecessary warnings", async t => {
  const { calls, result } = await submitEntry(t, [filledEntry], { ...entryQuestion, forceSolve: true });
  assert.equal(calls.length, 1);
  assert.equal(result.editor.template, entryQuestion.template);
  assert.equal(result.code, filledEntry);
  assert.doesNotMatch(result.message, /补拍|推断|修正|候选代码/);
});

test("force solve accepts sparse physical rows even without a statement and never renumbers them", async t => {
  const editorRows = mergeQuestion.template.split("\n").map((text, i) => ({ line: i + 1, text }))
    .filter(row => ![3, 4].includes(row.line));
  const question = { ...mergeQuestion, title: "编辑器题目", titleSource: "statement", statement: "", template: "",
    editor: { coverage: "partial", mode: "acm" }, editorRows, editorLastLine: 12, forceSolve: true };
  const { response, calls, result } = await submitEntry(t, [mergeCode], question);
  assert.equal(response.status, 200, result.error);
  assert.equal(calls.length, 1);
  const sent = JSON.parse(calls[0].input[0].content[0].text);
  assert.equal(sent.editor.mode, "function");
  assert.equal(sent.editorLastLine, 12);
  assert.deepEqual(sent.editorRows, editorRows);
  assert.equal(sent.template, "");
  assert.equal(result.code, mergeCode);
  assert.equal(result.editor.template, "");
  assert.equal(result.editor.coverage, "partial");
  assert.deepEqual(result.editorRows, editorRows);
  assert.match(result.message, /推断/);
});

test("a force request never invents a question or accepts fabricated line data", async t => {
  t.mock.method(globalThis, "fetch", async () => { throw new Error("unexpected model request"); });
  for (const editorRows of [[], [{ line: 0, text: "x" }], [{ line: 1, text: "x\ny" }],
    [{ line: 2, text: "a" }, { line: 2, text: "b" }], [{ line: 10, text: "b" }]]) {
    const response = await solve(new Request(site + "/api/solve-recognized", {
      method: "POST", headers: { "content-type": "application/json", "x-openai-key": key },
      body: JSON.stringify({ ...mergeQuestion, statement: "", template: "", forceSolve: true,
        editor: { mode: "function", coverage: "partial" }, editorRows, editorLastLine: 8 }),
    }));
    assert.equal(response.status, 400);
  }
});

const maxQuestion = {
  ...entryQuestion, title: "最大子数组和",
  statement: "返回非空连续子数组的最大和。示例输入：nums = [-2,1,-3,4,-1,2,1,-5,4]，输出：6。",
  template: "class Solution:\n    def maxSubArray(self, nums: list[int]) -> int:",
  editor: { mode: "acm", coverage: "complete" },
};
const maxAnswer = [
  maxQuestion.template,
  "        best = total = nums[0]",
  "        for value in nums[1:]:",
  "            total = max(value, total + value)",
  "            best = max(best, total)",
  "        return best",
].join("\n");

test("maxSubArray from a saved scan overrides an incorrect ACM hint before generation and validation", async t => {
  const { response, result, calls } = await submitEntry(t, [maxAnswer, maxAnswer], maxQuestion);
  assert.equal(response.status, 200, result.error);
  assert.equal(calls.length, 1);
  assert.equal(JSON.parse(calls[0].input[0].content[0].text).editor.mode, "function");
  assert.match(calls[0].instructions, /本题由评测平台调用/);
  assert.equal(result.editor.mode, "function");
  assert.equal(result.editor.template, maxQuestion.template);
  assert.equal(result.code, maxAnswer);
  assert.equal(result.message, "");
});

test("numbered editor and photo solve use the captured method rather than the ACM hint", async t => {
  const rows = maxQuestion.template.split("\n").map((text, i) => row(i + 1, text, 100 + i * 24));
  const editor = editorReport(rows, { editorCoverage: "complete", editorAtEnd: true });
  assert.equal((await scan("editor", [editor])).body.mode, "function");
  t.mock.method(globalThis, "fetch", async () => modelResponse({
    ...maxQuestion, ...editor, status: "solved", summary: "最大子数组和。", selectedOptions: [],
    code: maxAnswer, approach: "记录以当前数结尾的最大和。", complexity: "O(n)",
  }));
  const body = new FormData();
  body.set("photo", new Blob([Buffer.from(png, "base64")], { type: "image/png" }), "frame.png");
  const response = await solvePhoto(new Request(site + "/api/solve", {
    method: "POST", headers: { "x-openai-key": key }, body,
  }));
  const result = await response.json();
  assert.equal(response.status, 200, result.error);
  assert.equal(result.editor.mode, "function");
  assert.equal(result.code, maxAnswer);
  assert.equal(result.message, "");
});

test("an ACM template with a helper class keeps real input, output and its driver", async t => {
  const driver = "\n\ndef main():\n    print(Solution().maxSubArray(list(map(int, input().split()))))\n\nmain()";
  const question = { ...maxQuestion, template: maxQuestion.template + "\n        pass" + driver,
    editor: { mode: "function", coverage: "complete" } };
  const { result, calls } = await submitEntry(t, [maxAnswer + driver], question);
  assert.equal(JSON.parse(calls[0].input[0].content[0].text).editor.mode, "acm");
  assert.equal(result.code, maxAnswer + driver);
  assert.equal(result.editor.template, question.template);
  assert.equal(result.message, "");
});

test("a verified, uncalled ACM driver gets exactly one call while ambiguous drivers are left alone", async t => {
  const driver = "def main():\n    print(int(input()) + 1)";
  const question = { ...maxQuestion, title: "加一", statement: "输入一个整数，输出加一后的结果。",
    template: "def main():\n    pass" };
  const { result, calls } = await submitEntry(t, [driver], question);
  assert.equal(calls.length, 1);
  assert.equal(result.code, driver + "\n\nmain()");
  assert.equal(result.editor.template, question.template);
  assert.equal(result.message, "");
  const { completePythonDriver } = appModule("python-template-guard.ts");
  for (const code of [driver + "\nmain()", driver + "\nif __name__ == '__main__':\n    main()",
    driver.replace("main()", "main(n)"), "def main():\n    return 5", driver + "\ndef solve():\n    print(1)",
    driver + "\nrun(main)", maxAnswer]) {
    assert.equal(completePythonDriver(code), code);
  }
});

test("a real ACM entry warning never hides the candidate, even if a retry fails", async t => {
  const question = { ...maxQuestion, title: "加一", statement: "标准输入一个整数，标准输出加一后的结果。",
    template: "", editor: { mode: "acm", coverage: "complete" } };
  const code = "def add(n):\n    return n + 1";
  for (const [name, retry] of Object.entries({
    invalid: code, network: new Response("upstream", { status: 502 }), unreadable: { status: "unreadable", code: "" },
    unrelated: { title: "两数之和", code: filledEntry },
  })) {
    await t.test(name, async part => {
      const { response, result, calls } = await submitEntry(part, [code, retry], question);
      assert.equal(calls.length, 2);
      assert.equal(response.status, 200);
      assert.equal(result.status, "solved");
      assert.equal(result.code, code);
      assert.equal(result.statement, question.statement);
      assert.match(result.message, /候选代码.*标准输入输出/);
    });
  }
});

test("a matching code answer is still visible when the explanation is incomplete", async t => {
  const { response, result } = await submitEntry(t, [{ code: maxAnswer, approach: "", complexity: "" }], maxQuestion);
  assert.equal(response.status, 200);
  assert.equal(result.code, maxAnswer);
  assert.match(result.message, /讲解不完整/);
});

test("no fallback is invented for an empty response or another question", async t => {
  for (const candidate of [{ code: "" }, { title: "两数之和", code: filledEntry }]) {
    await t.test(candidate.title || "empty", async part => {
      const { response, result } = await submitEntry(part, [candidate, candidate], maxQuestion);
      assert.equal(response.status, 502);
      assert.ok(!result.code);
    });
  }
});

test("a captured two-line Solution signature is preserved and only the body is added", async t => {
  for (const extra of ["", "\nprint(Solution().twoSum([2, 7], 9))", "\n    # sample\nif __name__ == '__main__':\n    print('example')"]) {
    await t.test(extra || "no extra statements", async part => {
      const { response, result, calls } = await submitEntry(part, [filledEntry + extra]);
      assert.equal(response.status, 200);
      assert.equal(calls.length, 1);
      assert.equal(result.code, filledEntry);
      assert.equal(result.statement, entryQuestion.statement);
      assert.equal(result.editor.template, entryQuestion.template);
      assert.deepEqual(appModule("editor-template.ts").editorLabels(result.editor, result.code), ["在原第 2 行后新增 6 行"]);
    });
  }
});

test("an invalid change to a bare signature retries with the original prompt and reattaches the untouched header", async t => {
  const { response, result, calls } = await submitEntry(t, [filledEntry.replace("twoSum", "other"), methodBody.join("\n")]);
  assert.equal(response.status, 200);
  assert.equal(calls.length, 2);
  assert.match(calls[1].instructions, /仅返回函数体/);
  assert.equal(JSON.parse(calls[1].input[0].content[0].text).template, entryQuestion.template);
  assert.equal(result.code, filledEntry);
  assert.equal(result.editor.template, entryQuestion.template);
  assert.equal(result.statement, entryQuestion.statement);
});

test("body repair preserves literal whitespace and cannot wrap an unrelated declaration or an example", () => {
  const { emptyPythonEntry, completePythonEntry } = appModule("python-template-guard.ts");
  const slot = emptyPythonEntry(entryQuestion.template);
  const body = '    text = """first\nsecond"""\n    return text';
  assert.equal(completePythonEntry(slot, body, true),
    entryQuestion.template + '\n        text = """first\nsecond"""\n        return text');
  for (const wrong of ["print(123)", "def other(x):\n    return x", "class Other:\n    pass"]) {
    assert.equal(completePythonEntry(slot, wrong, true), wrong);
  }
  assert.equal(emptyPythonEntry(filledEntry), undefined);
  assert.equal(emptyPythonEntry(entryQuestion.template + "\n        pass"), undefined);
});

test("invalid statements outside the empty method cannot alter the template or leak repair instructions to the user", async t => {
  const bad = filledEntry + "\n    return [1, 2]";
  const { response, result, calls } = await submitEntry(t, [bad, bad]);
  assert.equal(response.status, 200);
  assert.equal(calls.length, 2);
  assert.equal(result.code, bad);
  assert.equal(result.editor.template, entryQuestion.template);
  assert.equal(result.statement, entryQuestion.statement);
  assert.match(result.message, /候选代码.*原模板/);
  assert.doesNotMatch(result.message, /删除|原第|多加|修正候选/);
});

test("existing implementations and real template drivers stay protected, even when they end in print", async t => {
  const template = filledEntry + "\nprint(Solution().twoSum([2, 7], 9))";
  const { response, result, calls } = await submitEntry(t, [filledEntry, template], { ...entryQuestion, template });
  assert.equal(response.status, 200);
  assert.equal(calls.length, 2);
  assert.doesNotMatch(calls[1].instructions, /本轮仅修复空函数体/);
  assert.equal(result.code, template);
  assert.equal(result.editor.template, template);
  const { editorLabels } = appModule("editor-template.ts");
  assert.doesNotMatch(editorLabels(result.editor, filledEntry).join(""), /删除/);
  assert.match(editorLabels({ ...result.editor, template: entryQuestion.template + "\n        pass" }, filledEntry)[0], /占位处补入/);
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

