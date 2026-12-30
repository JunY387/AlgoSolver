/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS test runner. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

function load(name) {
  const fileName = resolve(__dirname, "../app", name + ".ts");
  const { outputText } = ts.transpileModule(readFileSync(fileName, "utf8"), {
    fileName, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  });
  const exports = {};
  new Function("exports", "require", outputText)(exports, load);
  return exports;
}
const { joinDocument, readDocumentLines } = load("document-join");
const { editorRowLimit, sourceLimit } = load("editor-collection");
const block = ["    for item in items:", "        score += item", "    return score"];
const head = "def total(items):", tail = "print(total([1, 2]))";

test("a single valid screen is lossless, including real empty rows and repeated source", () => {
  const input = Object.freeze(["", "\talpha(1)  ", "    ", "    print('x  y')", "    print('x  y')", ""]);
  assert.deepEqual(readDocumentLines(input), input);
  assert.deepEqual(readDocumentLines(["x"]), ["x"]);
  assert.equal(readDocumentLines(Array(400).fill("x")).length, 400);
  const full = ["x".repeat(16_000), "y".repeat(16_000), "z".repeat(15_998)];
  assert.deepEqual(readDocumentLines(full), full);
  assert.equal(readDocumentLines([...full, ""]), null);
});

test("bad or oversized OCR input rejects the page without dropping lines", () => {
  for (const value of [null, {}, "one", [], ["", "\t ", ""], ["ok", 1], ["ok", null], ["ok", , "last"],
    ["x".repeat(16_001)], Array(401).fill("x"), ...["\r", "\n", "\r\n", "\u2028", "\u2029"].map(s => ["start", "A" + s + "B", "end"])]) {
    assert.equal(readDocumentLines(value), null);
  }
});

test("unique overlap appends or prepends, preserving original trailing spaces, blank lines and duplicates", () => {
  const old = [block[0] + "  ", "", block[1], block[1], block[2]];
  const other = [block[0], "\t", block[1] + "\t", block[1], block[2] + " "];
  const a = Object.freeze([head, ...old]);
  const b = Object.freeze([...other, tail, tail]);
  assert.deepEqual(joinDocument(a, b), { kind: "merged", lines: [...a, tail, tail], overlap: 5, edge: "end" });
  assert.deepEqual(joinDocument(b, a), { kind: "merged", lines: [head, ...b], overlap: 5, edge: "start" });
});

test("only the overlap is collapsed; nonadjacent identical statements remain in the document", () => {
  const a = [head, "    log()", ...block];
  const b = [...block, "    log()", tail];
  assert.deepEqual(joinDocument(a, b).lines, [...a, "    log()", tail]);
});

test("a covered page is a no-op, even in the middle of a document or a repeated region", () => {
  const current = [head, ...block, ...block, tail];
  for (const screen of [current, block, block.map(s => s + "  "), [head], [tail]]) {
    assert.deepEqual(joinDocument(current, screen), { kind: "duplicate" });
  }
});

test("a unique page surrounding the old document can extend both ends only with strong evidence", () => {
  assert.deepEqual(joinDocument(block, [head, ...block, tail]), {
    kind: "merged", lines: [head, ...block, tail], overlap: 3, edge: "end",
  });
  const short = block.slice(1);
  assert.deepEqual(joinDocument(short, [head, ...short, tail]), { kind: "ambiguous" });
  assert.deepEqual(joinDocument(short, [...short, tail]), {
    kind: "weak", lines: [...short, tail], overlap: 2, edge: "end",
  });
});

test("a short seam stays separate for AI stitching even when blank rows inflate its line count", () => {
  for (const seam of [[block[0]], [block[1], block[2]], [block[0], "", " ", block[1]], ["    result = 3", "}"]]) {
    const lines = [head, ...seam, tail];
    assert.deepEqual(joinDocument([head, ...seam], [...seam, tail]), { kind: "weak", lines, overlap: seam.length, edge: "end" });
    assert.deepEqual(joinDocument([...seam, tail], [head, ...seam]), { kind: "weak", lines, overlap: seam.length, edge: "start" });
  }
});

test("no implicit alignment on punctuation, weak boilerplate, ambiguous repetition, or multiple directions", () => {
  for (const seam of [["}"], ["", "  "], ["}", ");", "};"], ["pass", "return", "}"], ["1234"], ["first()", "}", ";"]]) {
    assert.deepEqual(joinDocument([head, ...seam], [...seam, tail]), { kind: "ambiguous" });
  }
  for (const [a, b] of [
    [[head, ...block, ...block], [...block, tail]],
    [[head, ...block], [...block, ...block, tail]],
    [[head, "func()", "func()"], ["func()", "func()", tail]],
    [[head, ...block], [...block, tail, head]],
    [[head, block[0], block[1], block[0]], [block[0], block[1], block[0], tail]],
  ]) {
    assert.deepEqual(joinDocument(a, b), { kind: "ambiguous" });
  }
});

test("an OCR discrepancy, different indent, changed literal, or omitted interior row cannot be bypassed", () => {
  const current = [head, block[0], "        log('a  b')", block[2]];
  for (const changed of ["        log('a b')", "\t\tlog('a  b')", "        1og('a  b')", "        LOG('a  b')", ""]) {
    assert.deepEqual(joinDocument(current, [block[0], changed, block[2], tail]), { kind: "disjoint" });
  }
  assert.deepEqual(joinDocument(current, [block[0], block[2], tail]), { kind: "disjoint" });
  assert.deepEqual(joinDocument(current, ["completely()", "different()"]), { kind: "disjoint" });
});

test("three nonempty rows need two distinct anchors and accept non-Latin identifiers", () => {
  const seam = ["    合计 = 0", "    合计 += 变量", "}"];
  assert.equal(joinDocument([head, ...seam], [...seam, tail]).kind, "merged");
  const weak = ["  execute()", "    execute()", "}"];
  assert.equal(joinDocument([head, ...weak], [...weak, tail]).kind, "ambiguous");
});

test("combined row and character limits count each shared row once and reject overflow, never truncate", () => {
  const prefix = [...Array(editorRowLimit - block.length - 1).fill(""), ...block];
  assert.equal(joinDocument(prefix, [...block, tail]).lines.length, editorRowLimit);
  assert.deepEqual(joinDocument(prefix, [...block, tail, tail]), { kind: "limit" });
  const padding = sourceLimit - ["", "", "", ...block, tail].join("\n").length - 32_000;
  const source = ["a".repeat(16_000), "b".repeat(16_000), "c".repeat(padding), ...block];
  assert.equal(joinDocument(source, [...block, tail]).lines.join("\n").length, sourceLimit);
  assert.deepEqual(joinDocument(source, [...block, tail + "!"]), { kind: "limit" });
  assert.deepEqual(joinDocument([...block, tail + "!"], source), { kind: "limit" });
});
