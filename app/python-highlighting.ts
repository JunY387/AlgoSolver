export type PythonTokenKind = "keyword" | "constant" | "builtin" | "function" | "type" | "string" | "comment" | "number" | "operator";
export type PythonToken = { text: string; kind?: PythonTokenKind };
export type PythonLine = { text: string; ending: string; tokens: PythonToken[] };

const keywords = new Set("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield".split(" "));
const builtins = new Set("abs all any ascii bin bool breakpoint bytearray bytes callable chr classmethod compile complex delattr dict dir divmod enumerate eval exec filter float format frozenset getattr globals hasattr hash help hex id input int isinstance issubclass iter len list locals map max memoryview min next object oct open ord pow print property range repr reversed round set setattr slice sorted staticmethod str sum super tuple type vars zip __import__".split(" "));
const constants = new Set(["True", "False", "None", "Ellipsis", "NotImplemented"]);

// Scan each physical line, carrying string delimiters across CRLF/LF and page boundaries.
// Gaps between recognized tokens are copied straight from the source.
const lexeme = /(#[^\r\n]*)|((?:br|rb|fr|rf|tr|rt|[rubft])?("""|'''|"|'))|(0x[\da-f_]+|0b[01_]+|0o[0-7_]+|(?:\d[\d_]*(?:\.[\d_]*)?|\.\d[\d_]*)(?:e[+-]?\d[\d_]*)?j?)|([_\p{ID_Start}][\p{ID_Continue}]*)|([+\-*/%@&|^~!=<>:]+)|[^\s]/giu;

function stringEnd(text: string, start: number, delimiter: string): number {
  for (let i = start; i < text.length; i++) {
    if (text[i] === "\\") i++;
    else if (text.startsWith(delimiter, i)) return i + delimiter.length;
  }
  return -1;
}

function nameKind(name: string, previous: string, line: string, end: number): PythonTokenKind | undefined {
  if (previous === "def" || previous === "@") return "function";
  if (previous === "class") return "type";
  if (keywords.has(name)) return "keyword";
  if (constants.has(name)) return "constant";
  if (builtins.has(name) && previous !== ".") return "builtin";
  while (line[end] === " " || line[end] === "\t") end++;
  if (line[end] === "(") return "function";
  return undefined;
}

export function highlightPythonLines(source: string): PythonLine[] {
  const parts = source.split(/(\r\n?|\n)/);
  const result: PythonLine[] = [];
  let delimiter = "";
  for (let i = 0; i < parts.length; i += 2) {
    const text = parts[i];
    const tokens: PythonToken[] = [];
    function emit(value: string, kind?: PythonTokenKind) {
      if (!value) return;
      const last = tokens.at(-1);
      if (last && last.kind === kind) last.text += value;
      else tokens.push({ text: value, kind });
    }

    function readString(start: number, contentStart: number) {
      const end = stringEnd(text, contentStart, delimiter);
      emit(text.slice(start, end < 0 ? text.length : end), "string");
      const continued = end < 0 && (delimiter.length === 3 || (text.match(/\\+$/)?.[0].length ?? 0) % 2 === 1);
      if (!continued) delimiter = "";
      return end < 0 ? text.length : end;
    }

    let cursor = delimiter ? readString(0, 0) : 0;
    let previous = "";
    lexeme.lastIndex = cursor;
    for (let match = lexeme.exec(text); match; match = lexeme.exec(text)) {
      emit(text.slice(cursor, match.index));
      const [value, comment, string, quote, number, name, operator] = match;
      if (string) {
        delimiter = quote;
        lexeme.lastIndex = readString(match.index, lexeme.lastIndex);
      } else if (name) emit(value, nameKind(value, previous, text, lexeme.lastIndex));
      else if (comment) emit(value, "comment");
      else if (number) emit(value, "number");
      else if (operator) emit(value, "operator");
      else emit(value);
      cursor = lexeme.lastIndex;
      previous = value;
    }
    emit(text.slice(cursor));
    result.push({ text, ending: parts[i + 1] ?? "", tokens });
  }
  return result;
}
