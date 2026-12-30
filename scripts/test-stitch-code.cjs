/* eslint-disable @typescript-eslint/no-require-imports -- Offline route runner. */
const assert = require("node:assert/strict");
const test = require("node:test");
const { loadRoute, mockModel } = require("./code-route-test-utils.cjs");
/* eslint-enable @typescript-eslint/no-require-imports */

const POST = loadRoute("stitch-code");
const key = "sk-offline-placeholder";
function request(payload, headers = {}) {
  return POST(new Request("https://algo.example/api/stitch-code", {
    method: "POST", headers: { "content-type": "application/json", "x-openai-key": key, ...headers },
    body: typeof payload === "string" ? payload : JSON.stringify(payload),
  }));
}

// Synthetic JPEG signature. The route validates the envelope without sending any pictures to a real model.
function jpeg(bytes = 13) {
  const contents = Buffer.alloc(bytes);
  contents.writeUIntBE(0xffd8ff, 0, 3);
  return "data:image/jpeg;base64," + contents.toString("base64");
}
const lines = ["fn size(xs: &[u8]) -> usize {", "    xs.len()", "}"];
const reference = {
  status: "solved", title: "取长度", summary: "读取切片的长度。", message: "",
  approach: "我在第 1–3 行取切片长度。空切片的结果为零。", complexity: "若推断正确，时间和空间均为 O(1)。",
  code: lines.join("\n"), inferredLines: [2], assumptions: "第 2 行被挡住，根据函数名和返回类型推断读取长度。",
};

test("one multimodal request preserves capture order, repetitions, partial numbers, standalone images and notes", async t => {
  const calls = mockModel(t, reference);
  const frames = [
    { lines: [lines[2]], numbers: [39] }, { image: jpeg() },
    { lines: [lines[0], lines[2]], numbers: [37, 39], image: jpeg(7) },
    { lines: ["zugehöriger Kommentar", "返回字节数"] }, { lines: [lines[2]], numbers: [39] },
  ];
  const response = await request({ frames });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), reference);
  assert.equal(calls.length, 1);
  const [{ url, init, body }] = calls;
  assert.equal(url, "https://api.openai.com/v1/responses");
  assert.equal(init.headers.Authorization, "Bearer " + key);
  assert.equal(init.redirect, "manual");
  assert.equal(body.store, false);
  assert.equal(body.model, "gpt-6.2-astra");
  assert.equal(body.text.format.strict, true);
  assert.deepEqual(body.text.format.schema.required.sort(), Object.keys(reference).sort());
  assert.match(body.instructions, /乱序/);
  assert.match(body.instructions, /局部逻辑/);
  assert.match(body.instructions, /补写、改动或不确定/);
  assert.match(body.instructions, /第 N 行/);
  const expected = frames.flatMap(({ lines = [], numbers, image }, index) => [
    { type: "input_text", text: JSON.stringify({ frame: index + 1, lines, numbers, imageAttached: !!image }) },
    ...(image ? [{ type: "input_image", image_url: image, detail: "high" }] : []),
  ]);
  assert.deepEqual(body.input, [{ role: "user", content: expected }]);
});

test("a description of the operations alone can produce an explicitly inferred draft", async t => {
  const calls = mockModel(t, { ...reference, code: "total ← 0\ntotal ← total + value", inferredLines: [],
    assumptions: "根据说明推测伪代码，未拍到实际代码。", approach: "第 1–2 行假定从零开始累加。" });
  const reply = await (await request({ frames: [{ lines: ["从零开始，逐个把元素值加到总和上。"] }] })).json();
  assert.equal(reply.status, "solved");
  assert.deepEqual(reply.inferredLines, [1, 2]);
  assert.match(reply.assumptions, /未拍到实际代码/);
  assert.match(calls[0].body.instructions, /全部行都标记为推测/);
});

test("a single photo can be analyzed and a weak citation never discards a useful partial explanation", async t => {
  const approach = "我先检查切片的长度。";
  const calls = mockModel(t, { ...reference, inferredLines: [3, 2, 3, 0, 5], approach });
  const result = await (await request({ frames: [{ image: jpeg() }] })).json();
  assert.equal(result.status, "solved");
  assert.deepEqual(result.inferredLines, [2, 3]);
  assert.equal(result.code, reference.code);
  assert.equal(result.approach, approach);
  assert.match(result.assumptions, /行号未能核实/);
  assert.equal(calls.length, 1);
});

test("text-only drafts mark unobserved lines even if the model overlooked a gap", async t => {
  mockModel(t, { ...reference, inferredLines: [], assumptions: "", code: lines.join("\r\n") });
  const reply = await (await request({ frames: [{ lines: [lines[2]] }, { lines: [lines[0]] }] })).json();
  assert.equal(reply.code, reference.code);
  assert.deepEqual(reply.inferredLines, [2]);
  assert.match(reply.assumptions, /核对/);
});

test("rejects invalid input before calling the model, including mismatched numbers, URLs and malformed JPEGs", async t => {
  const calls = mockModel(t);
  for (const frames of [null, [], "x", [null], [[]], [{}], [{ lines: [3] }], [{ lines: ["A\nB"] }], [{ lines: [" "] }],
    [{ numbers: [1], image: jpeg() }], [{ lines, numbers: [2] }], [{ lines, numbers: [2, 3, null] }],
    ...[-1, 0, 1.1, "2", Number.MAX_SAFE_INTEGER + 1].map(n => [{ lines, numbers: [1, n, 3] }])]) {
    assert.equal((await request({ frames })).status, 400);
  }
  for (const image of [null, "https://other.example/photo", "data:image/png;base64,/9j/", "data:image/jpeg;base64,AAAA",
    "data:image/jpeg;base64,/9j/!$$=", "data:image/jpeg;base64,/9j/A"]) {
    assert.equal((await request({ frames: [{ lines, image }] })).status, 415);
  }
  assert.equal((await request({ frames: [{ lines }] }, { "x-openai-key": "" })).status, 401);
  assert.equal((await request({ frames: [{ lines }] }, { origin: "https://other.example" })).status, 403);
  assert.equal((await request({ frames: [{ lines }] }, { "content-type": "text/plain" })).status, 400);
  assert.equal((await request("{")).status, 400);
  assert.equal(calls.length, 0);
});

test("allows exactly 64 frames and 2 MiB JPEGs and bounds the entire JSON body at 24 MiB", async t => {
  const calls = mockModel(t, reference, reference);
  const frames = Array.from({ length: 64 }, () => ({ lines }));
  assert.equal((await request({ frames })).status, 200);
  assert.equal((await request({ frames: [...frames, { lines }] })).status, 413);
  const maxBytes = 2 * 1024 * 1024;
  assert.equal((await request({ frames: [{ image: jpeg(maxBytes) }] })).status, 200);
  assert.equal((await request({ frames: [{ image: jpeg(maxBytes + 1) }] })).status, 413);
  const oversized = Array(9).fill({ image: jpeg(maxBytes) });
  assert.equal((await request({ frames: oversized })).status, 413);
  assert.equal((await request({ frames }, { "content-length": String(24 * 1024 * 1024 + 1) })).status, 413);
  assert.equal(calls.length, 2);
});

test("no evidence yields a rescan hint and model errors propagate without extra calls", async t => {
  const calls = mockModel(t, { ...reference, status: "unreadable", message: "请补拍函数体。" },
    Response.json({ error: { code: "rate_limit_exceeded" } }, { status: 429 }));
  const payload = { frames: [{ image: jpeg() }] };
  assert.deepEqual(await (await request(payload)).json(), {
    status: "unreadable", title: "", summary: "", approach: "", complexity: "", code: "",
    message: "请补拍函数体。", assumptions: "", inferredLines: [],
  });
  assert.equal((await request(payload)).status, 429);
  assert.equal(calls.length, 2);
});
