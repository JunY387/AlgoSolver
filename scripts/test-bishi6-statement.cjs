/* eslint-disable @typescript-eslint/no-require-imports -- Standalone offline regression. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

require.extensions[".ts"] = (module, file) => {
  const { outputText } = ts.transpileModule(readFileSync(file, "utf8"), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  });
  module._compile(outputText, file);
};
const { mergeStatementTranscript, finalizeStatementTranscript } = require("../app/question-collection.ts");

const statement = [
  "描述", "给定一个初始为空的多重集合 S，支持以下操作：", "1. 插入操作：给定整数 x，将 x 加入集合 S；",
  "2. 查询操作：输出 S 中的最小元素；", "3. 删除操作：删除 S 中的一个最小元素。",
  "输入描述：", "第一行包含整数 n (1 ≤ n ≤ 10^6)，表示操作总数。",
  "接下来 n 行，每行包含整数 op 和（可选的）x，其含义如下：",
  "• 若 op = 1，则后接整数 x (1 ≤ x < 2^31)；", "• 若 op = 2 或 op = 3，则仅包含 op。",
  "输出描述：", "对于每个查询操作 (op = 2)，输出一行，包含当前多重集合中最小元素。",
].join("\n");
const inline = "示例1\n输入：7\n1 5\n1 3\n2\n1 10\n2\n3\n2\n输出：3\n3\n5";
const split = inline.replace("输入：7", "输入：\n7").replace("输出：3", "输出：\n3");
const original = statement + "\n" + inline;

test("BISHI6 retains one output description and one complete numbered sample", () => {
  const dirty = statement + "\n输出描述：\n" + inline + "\n输出描述：\n" + split;
  assert.equal(finalizeStatementTranscript(dirty).trimEnd(), original);
  const differentlyPrinted = "\u200b输　出描\u200b述：\u2028示　例１\u2028" + split.slice(4);
  assert.equal(mergeStatementTranscript(original, differentlyPrinted), original);
});

test("scrolling below the sample number cannot duplicate its input or output", () => {
  const outputOnly = "输出：\n3\n3\n5";
  for (const frame of [split, split.slice(4), outputOnly, "输出：\n3\n8\n5"]) {
    assert.equal(mergeStatementTranscript(original, frame), original);
  }
  assert.equal(mergeStatementTranscript(original, outputOnly + "\n8"), original + "\n8");
  const different = split.slice(4).replace("\n7\n", "\n9\n") + "\n8";
  assert.equal(mergeStatementTranscript(original, different), original);
  assert.equal(finalizeStatementTranscript(original + "\n" + split.slice(4)).trimEnd(), original);
});

test("a new sample number can reuse every data row, and partial samples can grow", () => {
  const next = split.replace("示例1", "示例2");
  assert.equal(mergeStatementTranscript(original, split + "\n" + next), original + "\n" + next);
  const partial = original.slice(0, original.indexOf("输出：3")) + "输出：";
  assert.equal(mergeStatementTranscript(partial, "输出：3\n3\n5"), original);
});
