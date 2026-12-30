/* eslint-disable @typescript-eslint/no-require-imports -- Offline route runner. */
const { readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { dirname, resolve } = require("node:path");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Load the route itself and exercise its real request parser and response validation.
const modules = new Map();
function load(path) {
  if (modules.has(path)) return modules.get(path);
  const exports = {};
  modules.set(path, exports);
  const { outputText } = ts.transpileModule(readFileSync(path, "utf8"), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, fileName: path,
  });
  const external = createRequire(path);
  new Function("exports", "require", outputText)(exports, id =>
    id.startsWith(".") ? load(resolve(dirname(path), id + ".ts")) : external(id));
  return exports;
}

function mockModel(t, ...responses) {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, init) => {
    calls.push({ url, init, body: JSON.parse(init.body) });
    const value = responses.shift();
    return value instanceof Response ? value : Response.json({ status: "completed",
      output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify(value) }] }] });
  });
  return calls;
}

function loadRoute(name) {
  return load(resolve(__dirname, "../app/api", name, "route.ts")).POST;
}

module.exports = { loadRoute, mockModel };
