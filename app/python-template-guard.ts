import { leadingIndent, maxIndentLevels, tabColumns } from "./code-indent";

type PythonStatement = {
  raw: string;
  code: string;
  indent: number;
  line: number;
  start: number;
  end: number;
  suite: boolean;
  semicolon: boolean;
  markedTodo: boolean;
  body: PythonStatement[];
};

const declaration = /^(?:(?:async\s+)?def|class)\s+([_\p{ID_Start}][\p{ID_Continue}]*)/u;
const todo = /(?:\bTODO\b|\bFIXME\b|待实现|请实现|补全代码)/iu;
const stub = /^(?:pass|\.\.\.|raise\s+NotImplementedError(?:\s*\([^]*\))?)$/u;
const tokenPattern = /#[^\n]*|"""(?:\\[^]|(?!""")[^\\])*(?:"""|(?![^]))|'''(?:\\[^]|(?!''')[^\\])*(?:'''|(?![^]))|"(?:\\[^]|[^"\\\n])*"|'(?:\\[^]|[^'\\\n])*'|\\\n|\n|\S/gu;

function pythonStatements(source: string) {
  const root: PythonStatement[] = [];
  const suites: PythonStatement[] = [];
  let start = 0;
  let line = 1;
  let depth = 0;
  let codeEnd = 0;
  let colon = -1;
  let semicolon = false;
  let markedTodo = false;

  function finish(end: number) {
    const raw = source.slice(start, end);
    if (raw.trim()) {
      const code = source.slice(start, codeEnd).trim();
      const spaces = /^[ \t]*/.exec(raw)?.[0] ?? "";
      const indent = [...spaces].reduce((width, char) => char === "\t" ? width + 8 - width % 8 : width + 1, 0);
      let parent = suites.length - 1;
      while (parent >= 0 && suites[parent].indent >= indent) parent--;
      // Comment indentation is not significant to Python's syntax.
      if (code) suites.length = parent + 1;
      const siblings = parent < 0 ? root : suites[parent].body;
      const inlineStart = colon + 1;
      const inlineStub = !semicolon && colon >= start && declaration.test(code) &&
        stub.test(source.slice(inlineStart, codeEnd).trim());
      const statement: PythonStatement = {
        raw: inlineStub ? source.slice(start, inlineStart) : raw,
        code: inlineStub ? source.slice(start, inlineStart).trim() : code,
        indent, line, start, end, semicolon, markedTodo, suite: inlineStub || colon === codeEnd - 1 && colon >= start,
        body: [],
      };
      siblings.push(statement);
      if (inlineStub) {
        statement.body.push({
          raw: source.slice(inlineStart, end), code: source.slice(inlineStart, codeEnd).trim(),
          indent: indent + 1, line, start: inlineStart, end, suite: false, semicolon: false, markedTodo, body: [],
        });
      } else if (statement.suite) {
        suites.push(statement);
      }
    }
    line += raw.split("\n").length;
    start = end + 1;
    codeEnd = start;
    colon = -1;
    semicolon = false;
    markedTodo = false;
  }

  for (const match of source.matchAll(tokenPattern)) {
    const token = match[0];
    if (token.startsWith("#")) {
      markedTodo ||= todo.test(token);
      continue;
    }
    if (token === "\\\n") continue;
    if (token === "\n") {
      if (depth === 0) finish(match.index);
      continue;
    }
    codeEnd = match.index + token.length;
    if (token === "(" || token === "[" || token === "{") depth++;
    if (token === ")" || token === "]" || token === "}") depth = Math.max(0, depth - 1);
    if (depth === 0 && token === ":") colon = match.index;
    if (depth === 0 && token === ";") semicolon = true;
  }
  if (start < source.length) finish(source.length);
  return root;
}

function isTodo(statement: PythonStatement) {
  return !statement.code && statement.markedTodo;
}

/** Describe the returned code without changing it. Physical alignment and nested suites both count. */
export function pythonIndentNotice(source: string) {
  const text = source.replace(/\r\n?/g, "\n");
  let deepest = maxIndentLevels;
  let deepestLine = 0;
  function observe(level: number, line: number) {
    if (level > deepest || (deepestLine && level === deepest && line < deepestLine)) {
      deepest = level;
      deepestLine = line;
    }
  }
  function visit(statements: PythonStatement[], depth: number) {
    for (const statement of statements) {
      if (!statement.code) continue;
      // An inline stub has a synthetic tree node on its parent's physical line.
      if (!statement.start || text[statement.start - 1] === "\n") observe(depth, statement.line);
      visit(statement.body, depth + 1);
    }
  }
  visit(pythonStatements(text), 0);
  // Interior whitespace in a multiline literal is data. Retain newlines for accurate line numbers.
  const visible = text.replace(tokenPattern, token => {
    if (token.startsWith("#")) return "";
    return token.includes("\n") && /^["']/u.test(token) ? token.replace(/[^\n]+/g, "x") : token;
  });
  const lines = visible.split("\n");
  for (const [index, line] of lines.entries()) {
    if (line.trim()) observe(Math.ceil(leadingIndent(line).columns / tabColumns), index + 1);
  }
  return deepestLine ? `缩进提示：第 ${deepestLine} 行达到 ${deepest} 层，超过常规的 ${maxIndentLevels} 层。` : "";
}

function isDocstring(statement: PythonStatement) {
  const text = statement.code.replace(/^[rRuU](?=["'])/u, "");
  if (!/^["']/u.test(text)) return false;
  const first = text.matchAll(tokenPattern).next().value;
  return first?.[0] === text;
}

function mutableStatements(statements: PythonStatement[], owner?: PythonStatement) {
  const executable = statements.filter(statement => !!statement.code);
  // A leading docstring is part of the interface and stays intact.
  const body = executable[0] && isDocstring(executable[0]) ? executable.slice(1) : executable;
  return new Set(statements.filter((statement, index) => {
    if (isTodo(statement)) return true;
    if (statement.semicolon) return false;
    const marked = statement.markedTodo || (index > 0 && isTodo(statements[index - 1]));
    return stub.test(statement.code)
      ? marked || !!owner && declaration.test(owner.code) && body.length === 1
      : marked && /^return\s+(?:None|\.\.\.)$/u.test(statement.code);
  }));
}

function hasEmptySuite(statement: PythonStatement) {
  return statement.suite && declaration.test(statement.code) && !statement.body.some(line => line.code);
}

function hasPlaceholder(statement: PythonStatement): boolean {
  return hasEmptySuite(statement) || mutableStatements(statement.body, statement).size > 0 || statement.body.some(hasPlaceholder);
}

function blockText(source: string, statement: PythonStatement): string {
  let last = statement;
  while (last.body.length) last = last.body[last.body.length - 1];
  return source.slice(statement.start, last.end);
}

const identifier = /^[_\p{ID_Start}][\p{ID_Continue}]*$/u;
const assignment = /^([_\p{ID_Start}][\p{ID_Continue}]*)(?:[ \t]*:[^=\n]+?)?[ \t]*=(?!=)/u;
const reserved = new Set(["__name__", "__builtins__", "input", "print", "open", "len", "int", "str", "list", "set", "dict", "range"]);

function supportingBindings(statement: PythonStatement): string[] | undefined {
  if (statement.semicolon) return undefined;
  if (!statement.code) return [];
  const named = declaration.exec(statement.code);
  if (named) return [named[1]];
  const assigned = assignment.exec(statement.code);
  if (assigned) return [assigned[1]];
  const imported = /^(?:from\s+[^;\n]+?\s+)?import\s+([^]+)$/u.exec(statement.code);
  if (!imported) return undefined;
  const bindings = imported[1].replace(/\\\n|#[^\n]*|[()]/g, "").split(",").map(part => part.trim()).filter(Boolean)
    .map(part => part.split(/\s+as\s+/u).at(-1)?.split(".")[0] ?? "");
  return bindings.length && bindings.every(name => identifier.test(name)) ? bindings : undefined;
}

const namedCall = /^([_\p{ID_Start}][\p{ID_Continue}]*)[ \t]*\([ \t]*\)$/u;
const scriptGuard = /^if[ \t]+__name__[ \t]*==[ \t]*(?:"__main__"|'__main__')[ \t]*:[ \t]*([^]*?)$/u;

function callsNewEntry(statement: PythonStatement, name: string) {
  if (statement.semicolon || statement.indent !== 0) return false;
  if (namedCall.exec(statement.code)?.[1] === name && !statement.body.length) return true;
  const guard = scriptGuard.exec(statement.code);
  if (!guard) return false;
  if (guard[1]) return namedCall.exec(guard[1])?.[1] === name && !statement.body.length;
  const body = statement.body.filter(line => !!line.code);
  return body.length === 1 && !body[0].body.length && namedCall.exec(body[0].code)?.[1] === name;
}

// Only a bare, verified Python entry can be completed from a body alone.
// Never extract part of an implemented template, a driver or multiple methods.
export function emptyPythonEntry(template: string) {
  const root = pythonStatements(template);
  if (root.length !== 1 || root[0].indent !== 0) return;
  const outer = root[0];
  const method = classHeader.test(outer.code);
  if (method && (!outer.suite || outer.body.length !== 1)) return;
  const entry = method ? outer.body[0] : outer;
  if (!functionHeader.test(entry.code) || !hasEmptySuite(entry) || entry.body.length) return;
  const padding = /^[ \t]*/.exec(entry.raw)![0];
  return { template, method, padding: padding + (padding.includes("\t") ? "\t" : "    ") };
}

type EmptyEntry = NonNullable<ReturnType<typeof emptyPythonEntry>>;

export function completePythonEntry(slot: EmptyEntry, candidate: string, bodyOnly: boolean) {
  if (!candidate.trim()) return candidate;
  const root = pythonStatements(candidate);
  if (!candidate.startsWith(slot.template + "\n")) {
    // A targeted retry requests a dedented body. Do not turn a different
    // class, entry point or test harness into a nested replacement.
    const leading = /^[ \t]*/.exec(candidate)![0];
    if (!bodyOnly || !root.length || !slot.padding.endsWith(leading) ||
        root.some(row => row.indent !== root[0].indent || declaration.test(row.code) ||
          scriptGuard.test(row.code) || row.code.startsWith("@") || /^print\s*\(/u.test(row.code))) return candidate;
    // Indent statements without modifying the data in multi-line strings.
    const padding = slot.padding.slice(0, slot.padding.length - leading.length);
    const body = candidate.replace(tokenPattern, (token, offset: number) =>
      token === "\n" && offset + 1 < candidate.length ? "\n" + padding : token);
    return slot.template + "\n" + padding + body;
  }

  // A generated smoke test after a complete function is not part of a
  // judge-called solution. Only omit a recognizable suffix beyond the
  // captured prefix. Unknown statements still go through the strict guard.
  const entry = slot.method ? root[0]?.body[0] : root[0];
  if (!entry?.body.some(line => line.code)) return candidate;
  const suffix = [...(slot.method ? root[0].body.slice(1) : []), ...root.slice(1)];
  const demo = (row: PythonStatement) => !row.code ||
    (!row.semicolon && !row.body.length && /^(?:print\s*\(|assert\s+)/u.test(row.code));
  if (!suffix.length || !suffix.every(row => demo(row) || (
    row.indent === 0 && scriptGuard.exec(row.code)?.[1] === "" && row.body.length && row.body.every(demo)
  ))) return candidate;
  return candidate.slice(0, suffix[0].start).trimEnd();
}

type PythonDefinition = { name: string; scope: string; topLevel: boolean; hasSelf: boolean };

const functionHeader = /^(?:async[ \t]+)?def[ \t]+([_\p{ID_Start}][\p{ID_Continue}]*)[ \t]*\([ \t\n]*(self(?=[ \t\n,:)=]))?/u;
const classHeader = /^class[ \t]+([_\p{ID_Start}][\p{ID_Continue}]*)/u;
const functionCall = /(?<![.\p{ID_Continue}])([_\p{ID_Start}][\p{ID_Continue}]*)\s*\(/gu;
const standardIo = /(?<![.\p{ID_Continue}])(?:input|print)\s*\(|\b(?:sys\.(?:stdin|stdout)|(?:stdin|stdout)\.(?:buffer|read|readline|readlines|write|writelines))\b|(?<![.\p{ID_Continue}])open\s*\(\s*[01](?=\s*[,)\n])/u;

function withoutPythonLiterals(code: string) {
  return code.replace(tokenPattern, token =>
    token.startsWith("#") || token.startsWith('"') || token.startsWith("'") ? " " : token);
}

/** Read entry and signature evidence from code, without executing generated Python. */
export function inspectPythonProgram(source: string) {
  const normalized = source.replace(/\r\n?/g, "\n");
  const root = pythonStatements(normalized);
  const definitions: PythonDefinition[] = [];
  const classes: string[] = [];
  let emptyBlockLine: number | undefined;

  function collect(block: PythonStatement[], scope: string) {
    for (const statement of block) {
      // Missing loop/branch bodies are common when two camera pages overlap.
      if (statement.suite && !statement.body.some(row => row.code)) emptyBlockLine ??= statement.line;
      const type = classHeader.exec(statement.code);
      const func = functionHeader.exec(statement.code);
      const name = type?.[1] ?? func?.[1];
      const nested = name ? (scope ? scope + "." + name : name) : scope;
      if (type) classes.push(nested);
      if (func) definitions.push({
        name: func[1], scope, topLevel: !scope && statement.indent === 0, hasSelf: !!func[2],
      });
      collect(statement.body, nested);
    }
  }

  const moduleFunctions = new Map<string, PythonStatement>();
  const inspected = new Set<PythonStatement>();
  const moduleCalls: string[] = [];
  const guardedCalls: string[] = [];
  let moduleIo = false;
  let executableIo = false;

  function execution(block: PythonStatement[], scope: "module" | "guard" | "function") {
    for (const statement of block) {
      const func = functionHeader.exec(statement.code);
      if (func && scope === "module" && statement.indent === 0) moduleFunctions.set(func[1], statement);
      if (func || classHeader.test(statement.code) || /^(?:import|from)\b/u.test(statement.code) ||
          /^if[ \t]+(?:False|0)[ \t]*:/u.test(statement.code) || !statement.code) continue;
      const lane = scope === "module" && scriptGuard.test(statement.code) ? "guard" : scope;
      const code = withoutPythonLiterals(statement.code);
      if (/^(?:[_\p{ID_Start}][\p{ID_Continue}]*\s*=\s*)?lambda\b/u.test(code)) continue;
      if (standardIo.test(code)) {
        if (lane !== "function") moduleIo = true;
        executableIo = true;
      }
      for (const [, name] of code.matchAll(functionCall)) {
        const target = moduleFunctions.get(name);
        if (!target) continue;
        if (lane === "module") moduleCalls.push(name);
        if (lane === "guard") guardedCalls.push(name);
        if (inspected.has(target)) continue;
        inspected.add(target);
        execution(target.body, "function");
      }
      execution(statement.body, lane);
    }
  }

  collect(root, "");
  execution(root.filter(statement => statement.indent === 0), "module");
  return { definitions, classes, moduleCalls, guardedCalls, moduleIo, executableIo, emptyBlockLine };
}

// A generated script may define its entire stdin/stdout driver but omit the
// last call. Only supply it for plain declarations with a single clear entry.
export function completePythonDriver(code: string, required?: string) {
  const root = pythonStatements(code);
  if (root.some(row => row.code && !/^(?:import|from|def|class)\s/u.test(row.code))) return code;
  const entries = root.filter(row => /^def\s+(?:main|solve)\s*\(\s*\)\s*(?:->\s*None\s*)?:$/u.test(row.code));
  if (entries.length !== 1) return code;
  const name = functionHeader.exec(entries[0].code)?.[1];
  if (!name || (required && name !== required)) return code;
  const completed = code.trimEnd() + "\n\n" + name + "()";
  return inspectPythonProgram(completed).executableIo ? completed : code;
}

/**
 * Keep every captured implemented statement at its original scope. Only a stub's
 * replacement slot and new module declarations may introduce statements.
 */
export function pythonTemplateIssue(template: string, candidate: string, newEntry?: string): string | undefined {
  const originalSource = template.replace(/\r\n?/g, "\n");
  const candidateSource = candidate.replace(/\r\n?/g, "\n");
  const original = pythonStatements(originalSource);
  const proposed = pythonStatements(candidateSource);
  const used = new Set([...reserved, ...original.flatMap(statement => supportingBindings(statement) ?? [])]);
  const blockContinuation = /^(?:elif|else|except|finally)\b/u;
  const mayAppendEntry = !!newEntry && !original.some(statement => callsNewEntry(statement, newEntry));

  function compare(before: PythonStatement[], after: PythonStatement[], owner?: PythonStatement): string | undefined {
    const editable = mutableStatements(before, owner);
    const fillEmptySuite = !!owner && hasEmptySuite(owner);
    const classBindings = owner && classHeader.test(owner.code)
      ? new Set(before.flatMap(statement => supportingBindings(statement) ?? [])) : undefined;
    let current = 0;
    let next = 0;
    while (current < before.length || next < after.length) {
      const existing = before[current];
      const replacement = after[next];
      if (existing && editable.has(existing)) {
        const start = current;
        while (current < before.length && editable.has(before[current])) current++;
        const expected = before[current];
        const first = next;
        while (next < after.length && (!expected || after[next].raw !== expected.raw)) next++;
        if (before.slice(start, current).some(statement => !!statement.code) &&
            !after.slice(first, next).some(statement => statement.code && !stub.test(statement.code))) {
          return "请实现原第 " + existing.line + " 行的占位代码。";
        }
        continue;
      }
      if (existing && replacement?.raw === existing.raw) {
        if (hasPlaceholder(existing)) {
          const issue = compare(existing.body, replacement.body, existing);
          if (issue) return issue;
        } else if (blockText(originalSource, existing) !== blockText(candidateSource, replacement)) {
          return "请原样保留原第 " + existing.line + " 行起的已实现代码，包括原有的函数体和入口。";
        }
        current++;
        next++;
        continue;
      }
      if (!owner && !existing && replacement && mayAppendEntry && newEntry && used.has(newEntry) &&
          callsNewEntry(replacement, newEntry) && after.slice(next + 1).every(statement => !statement.code)) {
        next++;
        continue;
      }
      if (fillEmptySuite && replacement && (!existing || !!replacement.code)) {
        next++;
        continue;
      }
      if (classBindings && replacement && !before[current - 1]?.code.startsWith("@")) {
        const helper = functionHeader.exec(replacement.code)?.[1];
        if (helper && !helper.startsWith("__") && !classBindings.has(helper)) {
          classBindings.add(helper);
          next++;
          continue;
        }
      }
      if (!owner && replacement && replacement.indent === 0 && !blockContinuation.test(existing?.code ?? "") &&
          !before[current - 1]?.code.startsWith("@")) {
        const added = supportingBindings(replacement);
        if (replacement.code.startsWith("@")) {
          const helper = after.slice(next + 1).find(statement => statement.code && !statement.code.startsWith("@"));
          const name = helper && functionHeader.exec(helper.code)?.[1];
          if (name && !used.has(name)) {
            next++;
            continue;
          }
        }
        if (added && added.every(name => !used.has(name))) {
          for (const name of added) used.add(name);
          next++;
          continue;
        }
      }
      return existing
        ? "请原样保留模板中的第 " + existing.line + " 行，且只在空缺位置实现逻辑。"
        : "候选答案在允许补写的位置之外新增了语句。只修正候选答案，保留原模板。";
    }
    if (fillEmptySuite && !after.some(statement => statement.code && !stub.test(statement.code))) {
      return "请补全原第 " + owner.line + " 行声明中空缺的代码。";
    }
  }

  return compare(original, proposed);
}

