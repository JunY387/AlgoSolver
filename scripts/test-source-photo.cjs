/* eslint-disable @typescript-eslint/no-require-imports -- Offline browser mocks. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

const source = readFileSync(resolve(__dirname, "../app/source-photo.ts"), "utf8");
const { outputText } = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
});
const prefix = "data:image/jpeg;base64,";
const limit = 2 * 1024 * 1024;
function jpeg(size = 101, type = "image/jpeg") {
  const bytes = Buffer.alloc(size, 0x42);
  bytes.writeUIntBE(0xffd8ff, 0, 3);
  bytes.writeUInt16BE(0xffd9, size - 2);
  return new Blob([bytes], { type });
}

function browser(encode) {
  const exports = {};
  const attempts = [];
  const canvas = {
    getContext: () => encode ? { drawImage() {} } : null,
    toDataURL(type, quality) {
      attempts.push([type, quality, canvas.width, canvas.height]);
      return encode(attempts.length);
    },
  };
  const bitmap = { width: 2048, height: 1024, closed: 0, close() { this.closed++; } };
  new Function("exports", "document", "createImageBitmap", outputText)(
    exports, { createElement: () => canvas }, async () => bitmap,
  );
  return { preview: exports.sourcePhotoPreview, attempts, bitmap };
}

test("normal 180000-character previews stay preferred in both modes", async () => {
  const url = prefix.padEnd(180000, "A");
  for (const readingCode of [false, true]) {
    const { preview, attempts, bitmap } = browser(attempt => attempt === 1 ? url + "A" : url);
    assert.equal(await preview(jpeg(), readingCode), url);
    assert.deepEqual(attempts, [["image/jpeg", .82, 1536, 768], ["image/jpeg", .72, 1280, 640]]);
    assert.equal(bitmap.closed, 1);
  }
});

test("only reading mode retains original JPEG bytes after canvas failure or four oversized previews", async () => {
  const photo = jpeg();
  const original = prefix + Buffer.from(await photo.arrayBuffer()).toString("base64");
  const tooLarge = prefix.padEnd(180001, "A");
  for (const [encode, count] of [[undefined, 0], [() => { throw new Error("canvas unavailable"); }, 1], [() => tooLarge, 4]]) {
    const { preview, attempts, bitmap } = browser(encode);
    assert.equal(await preview(photo), undefined);
    assert.equal(await preview(photo, false), undefined);
    assert.equal(await preview(photo, true), original);
    assert.equal(bitmap.closed, 3);
    assert.equal(attempts.length, count * 3);
  }
});

test("the original is byte-exact at 2 MiB and never used for oversized, non-JPEG or mislabeled input", async t => {
  const { preview } = browser();
  const photo = jpeg(limit);
  assert.equal(await preview(photo, true), prefix + Buffer.from(await photo.arrayBuffer()).toString("base64"));
  for (const invalid of [jpeg(limit + 1), jpeg(22, "image/png"), jpeg(22, ""), new Blob([], { type: "image/jpeg" })]) {
    const read = t.mock.method(invalid, "arrayBuffer");
    assert.equal(await preview(invalid, true), undefined);
    assert.equal(read.mock.callCount(), 0);
  }
  assert.equal(await preview(new Blob(["not-a-jpeg"], { type: "image/jpeg" }), true), undefined);
});

test("an unreadable original does not interrupt the OCR workflow", async t => {
  const { preview } = browser();
  const photo = jpeg();
  const read = t.mock.method(photo, "arrayBuffer", async () => { throw new Error("unreadable blob"); });
  assert.equal(await preview(photo), undefined);
  assert.equal(read.mock.callCount(), 0);
  assert.equal(await preview(photo, true), undefined);
  assert.equal(read.mock.callCount(), 1);
});
