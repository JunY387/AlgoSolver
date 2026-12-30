/* eslint-disable @typescript-eslint/no-require-imports -- Offline route runner. */
const assert = require("node:assert/strict");
const test = require("node:test");
const { loadRoute, mockModel } = require("./code-route-test-utils.cjs");
/* eslint-enable @typescript-eslint/no-require-imports */

const POST = loadRoute("explain-code");
const detect = loadRoute("detect");
const key = "sk-offline-placeholder";
const rows = [
  { line: 101, text: "\tint n = xs.size();  " },
  { line: 102, text: "" },
  { line: 103, text: "\treturn n; // 长度" },
];
const explanation = {
  status: "solved", title: "读取长度", summary: "返回集合长度。",
  approach: "我在第 101–103 行读取 xs 的长度并返回。空集合返回零。",
  complexity: "若 size 是常数时间，时间和额外空间均为 O(1)。", message: "",
};
function request(payload, headers = {}) {
  return POST(new Request("https://algo.example/api/explain-code", {
    method: "POST", headers: { "content-type": "application/json", "x-openai-key": key, ...headers },
    body: typeof payload === "string" ? payload : JSON.stringify(payload),
  }));
}

test("explains the exact numbered snippet using its own plain-text schema without generating code", async t => {
  const calls = mockModel(t, { ...explanation, code: "replacement" });
  const response = await request({ rows: rows.map(row => ({ ...row, extra: "ignore" })), title: "ignored" });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), explanation);
  assert.equal(calls.length, 1);
  const [{ url, init, body }] = calls;
  assert.equal(url, "https://api.openai.com/v1/responses");
  assert.equal(init.headers.Authorization, "Bearer " + key);
  assert.equal(init.redirect, "manual");
  assert.equal(body.store, false);
  assert.equal(body.model, "gpt-6.2-astra");
  assert.equal(body.text.format.strict, true);
  assert.deepEqual(body.text.format.schema.required.sort(), Object.keys(explanation).sort());
  assert.deepEqual(body.input, [{ role: "user", content: [{ type: "input_text", text: JSON.stringify({ rows }) }] }]);
  assert.match(body.instructions, /不解题/);
  assert.match(body.instructions, /中文第一人称/);
});

test("rejects invalid, unordered, gapped and blank input locally before API calls", async t => {
  const calls = mockModel(t);
  for (const input of [null, [], [null], ["x"], [{}], [{ line: 2, text: 3 }], [rows[1]],
    [rows[0], rows[2]], [rows[0], rows[0]], [rows[1], rows[0]],
    ...[0, -1, 1.5, "3", Number.MAX_SAFE_INTEGER + 1].map(line => [{ line, text: "x" }]),
    ...["    ", "\t", "a\nb", "a\rb", "a\u2028b", "a\u2029b"].map(text => [{ line: 2, text }])]) {
    assert.equal((await request({ rows: input })).status, 400);
  }
  assert.equal((await request({ rows }, { "x-openai-key": "" })).status, 401);
  assert.equal((await request({ rows }, { origin: "https://other.example" })).status, 403);
  assert.equal((await request({ rows }, { "content-type": "text/plain" })).status, 400);
  assert.equal((await request("{")).status, 400);
  assert.equal(calls.length, 0);
});

test("enforces 4000 lines and 48000 UTF-16 units including line breaks, independent of JSON byte size", async t => {
  const calls = mockModel(t, explanation);
  const many = Array.from({ length: 4000 }, (_, i) => ({ line: 101 + i, text: "字".repeat(11) }));
  many[0].text += "a"; // 44001 units and 3999 newlines.
  assert.equal((await request({ rows: many })).status, 200);
  many[0].text = "字".repeat(11) + "🙂";
  assert.equal((await request({ rows: many })).status, 413);
  const long = Array.from({ length: 4001 }, (_, i) => ({ line: i + 1, text: "a" }));
  assert.equal((await request({ rows: long })).status, 413);
  assert.equal(calls.length, 1);
});

test("does not pass through invented line references, truncated explanations or an incorrect response status", async t => {
  const failures = [
    { approach: "我在第 1 行读取长度。" }, { approach: "第 101 至 104 行。" },
    { approach: "第 103–101 行。" }, { approach: "没有引用行号。" }, { complexity: "" }, { status: "not_algorithm" },
  ];
  mockModel(t, ...failures.map(fields => ({ ...explanation, ...fields })));
  for (const fields of failures) {
    const response = await request({ rows });
    assert.equal(response.status, 502, JSON.stringify(fields));
    assert.ok((await response.json()).error);
  }
});

test("unreadable snippets get a rescan hint and upstream errors preserve HTTP status", async t => {
  mockModel(t, { ...explanation, status: "unreadable", message: "请补拍函数开头。" },
    Response.json({ error: { code: "rate_limit_exceeded" } }, { status: 429 }));
  assert.deepEqual(await (await request({ rows })).json(), {
    status: "unreadable", title: "", summary: "", approach: "", complexity: "", message: "请补拍函数开头。",
  });
  assert.equal((await request({ rows })).status, 429);
});

const plainRows = rows.map(({ text }, i) => ({ text, codeY: 124 + 28 * i }));
const plainPage = {
  status: "visible", kind: "algorithm", options: [], message: "",
  editorMode: "unknown", editorCoverage: "not_visible", editorAtEnd: false,
  editorFirstLine: 0, editorLastLine: 0, editorRows: [],
  numbering: "unnumbered", leftMarginVisible: true, plainQuality: "clear", visibleLineCount: 3, plainRows,
};
const numberedPage = {
  ...plainPage, numbering: "numbered", plainQuality: "unused", visibleLineCount: 0, plainRows: [],
  editorFirstLine: 101, editorLastLine: 103, editorAtEnd: true, editorCoverage: "partial",
  editorRows: rows.map((row, i) => ({ ...row, gutterY: plainRows[i].codeY, codeY: row.text ? plainRows[i].codeY : -1 })),
};
async function scan(query = "editor&mode=read") {
  const form = new FormData();
  const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1ioAAAAASUVORK5CYII=";
  form.set("photo", new Blob([Buffer.from(png, "base64")], { type: "image/png" }), "camera.png");
  const response = await detect(new Request("https://algo.example/api/detect?part=" + query, {
    method: "POST", headers: { "x-openai-key": key }, body: form,
  }));
  assert.equal(response.status, 200);
  return response.json();
}

test("the same read request transcribes a whole unnumbered block without inventing gutter numbers", async t => {
  const calls = mockModel(t, plainPage, { ...plainPage, plainQuality: "edge_clipped" });
  const expected = { status: "visible", unnumbered: true, lines: rows.map(row => row.text) };
  assert.deepEqual(await scan(), expected);
  assert.equal(calls.length, 1);
  const { body } = calls[0];
  assert.match(body.instructions, /先独立目测/);
  assert.match(body.instructions, /禁止因看不清数字降级/);
  assert.match(body.instructions, /折行不确定/);
  const schema = body.text.format.schema;
  assert.deepEqual(schema.properties.plainRows.items.required, ["text", "codeY"]);
  for (const field of ["numbering", "leftMarginVisible", "plainQuality", "visibleLineCount", "plainRows"]) {
    assert.ok(schema.required.includes(field));
  }
  const { message, ...clipped } = await scan();
  assert.equal(calls.length, 2);
  assert.deepEqual(clipped, expected);
  assert.match(message, /重叠/);
});

test("read mode rejects uncertain margins, mixed gutters, unreadable blocks, missing or shuffled rows", async t => {
  const errors = [
    { numbering: "uncertain" }, { numbering: "numbered" }, { leftMarginVisible: false },
    { plainQuality: "uncertain" }, { plainQuality: undefined }, { status: "unreadable" },
    { editorRows: [{ line: 19 }] }, { editorFirstLine: 1 }, { editorLastLine: 8 },
    { editorCoverage: "partial" }, { editorAtEnd: true }, { visibleLineCount: 4 },
    { plainRows: [], visibleLineCount: 0 }, { plainRows: [plainRows[0], plainRows[2]] },
    { plainRows: plainRows.toReversed() }, { plainRows: plainRows.map(row => ({ ...row, text: " " })) },
    ...[undefined, "20", -1, 1001, 159.1, 152].map(codeY => ({
      plainRows: [plainRows[0], plainRows[1], { ...plainRows[2], codeY }],
    })),
    ...[{ line: 42 }, { gutterY: 124 }, { text: "a\nb" }, { text: "x".repeat(48000) }].map(fields => ({
      plainRows: [{ ...plainRows[0], ...fields }, plainRows[1], plainRows[2]],
    })),
  ];
  const calls = mockModel(t, ...errors.map(fields => ({ ...plainPage, ...fields })));
  for (const fields of errors) {
    const reply = await scan();
    assert.equal(reply.status, "unreadable", Object.keys(fields).join(", "));
    assert.deepEqual(reply.rows, []);
    assert.equal(reply.lines, undefined);
    assert.match(reply.message, /补拍/);
  }
  assert.equal(calls.length, errors.length);
});

test("numbered pages keep their measured coordinates and solve mode never accepts an unnumbered page", async t => {
  const badPosition = { ...numberedPage, editorRows: numberedPage.editorRows.map(row => ({ ...row, gutterY: -1 })) };
  const calls = mockModel(t, numberedPage, badPosition, plainPage, numberedPage);
  const numbered = await scan();
  assert.deepEqual(numbered, { status: "visible", firstLine: 101, lastLine: 103,
    rows: numberedPage.editorRows, mode: "unknown", atEnd: true, message: "" });
  assert.equal((await scan()).status, "unreadable");
  const rejected = await scan("editor");
  assert.notEqual(rejected.status, "visible");
  assert.equal(rejected.lines, undefined);
  assert.deepEqual(rejected.rows, []);
  assert.deepEqual(await scan("editor"), numbered);
  assert.equal(calls.length, 4);
  for (const { body } of calls.slice(2)) {
    assert.doesNotMatch(body.instructions, /plainRows|unnumbered/);
    assert.equal(body.text.format.schema.properties.numbering, undefined);
    assert.equal(body.text.format.schema.properties.plainRows, undefined);
  }
});

test("only explicit unnumbered reads explain the local 1-based index, with no guessed source numbers", async t => {
  const local = rows.map(({ text }, i) => ({ line: i + 1, text }));
  const expected = { ...explanation, approach: "我在第 1–3 行取得并返回集合长度。" };
  const calls = mockModel(t, expected, explanation, explanation);
  for (const input of [rows, local.slice(1), [local[0], local[2]], [local[0], local[0]]]) {
    assert.equal((await request({ rows: input, unnumbered: true })).status, 400);
  }
  for (const flag of ["true", 1, null]) assert.equal((await request({ rows: local, unnumbered: flag })).status, 400);
  assert.equal(calls.length, 0);
  const payload = { unnumbered: true, rows: local };
  assert.deepEqual(await (await request(payload)).json(), expected);
  assert.deepEqual(JSON.parse(calls[0].body.input[0].content[0].text), payload);
  assert.match(calls[0].body.instructions, /本次收录从 1 开始的本地标号/);
  assert.match(calls[0].body.instructions, /只用“第 N 行”或“第 N–M 行”/);
  assert.equal((await request(payload)).status, 502);
  assert.deepEqual(await (await request({ rows, unnumbered: false })).json(), explanation);
  assert.match(calls[2].body.instructions, /屏幕上的真实行号/);
  assert.equal(calls.length, 3);
});
