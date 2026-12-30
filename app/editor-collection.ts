import type { EditorCoverage, EditorMode } from "./editor-template";

export const editorRowLimit = 4000;
const templateLimit = 16_000;
export const sourceLimit = 48_000;

export type EditorRow = { line: number; text: string };
export type EditorCollection = {
  rows: EditorRow[];
  mode: EditorMode;
  frames: number;
  endLine?: number;
  // The last printed number can be legible even when its source text is clipped.
  observedThrough?: number;
  // A code excerpt can start anywhere in a file. Only a visible gutter
  // number sets this boundary. Solve-mode templates always start at 1.
  observedFrom?: number;
};
export type EditorPage = { firstLine: number; lastLine: number; rows: EditorRow[]; atEnd: boolean; mode: EditorMode };

export function readEditorRows(value: unknown): EditorRow[] | null {
  if (!Array.isArray(value) || value.length > 400) return null;

  const rows = new Map<number, EditorRow>();
  const ambiguous = new Set<number>();
  for (const row of value) {
    if (!row || typeof row !== "object") continue;
    const { line, text } = row as Record<string, unknown>;
    if (typeof line !== "number" || !Number.isSafeInteger(line) || line < 1 ||
        typeof text !== "string" || text.length > templateLimit || /[\r\n]/.test(text)) continue;

    const previous = rows.get(line);
    if (previous && previous.text !== text) {
      ambiguous.add(line);
      rows.delete(line);
    } else if (!ambiguous.has(line)) {
      rows.set(line, { line, text });
    }
  }
  return [...rows.values()];
}

export function verifyEditorPageReads(first: EditorPage, second: EditorPage): EditorPage {
  const mode = first.mode === second.mode ? first.mode : "unknown";
  const validBounds = (page: EditorPage) => Number.isSafeInteger(page.firstLine) && page.firstLine > 0 &&
    Number.isSafeInteger(page.lastLine) && page.lastLine >= page.firstLine;
  const empty: EditorPage = { firstLine: 0, lastLine: 0, rows: [], mode, atEnd: false };
  if (!validBounds(first) || !validBounds(second)) return empty;

  const from = Math.max(first.firstLine, second.firstLine);
  const through = Math.min(first.lastLine, second.lastLine);
  const witness = new Map((readEditorRows(second.rows) ?? []).map(row => [row.line, row.text]));
  const rows = (readEditorRows(first.rows) ?? []).filter(row =>
    row.line >= from && row.line <= through && witness.get(row.line) === row.text
  ).sort((a, b) => a.line - b.line);
  if (!rows.length) return empty;

  const lastLine = rows[rows.length - 1].line;
  return {
    firstLine: rows[0].line, lastLine, rows, mode,
    atEnd: first.atEnd && second.atEnd && first.lastLine === lastLine && second.lastLine === lastLine,
  };
}

export function startEditorCollection(): EditorCollection {
  return { rows: [], mode: "unknown", frames: 0 };
}

// A disagreement can be caused by a shifted gutter reading. On such a frame,
// extend only a contiguous section tied to an existing, unambiguous numbered line.
function anchoredRows(known: Map<number, EditorRow>, incoming: EditorRow[]) {
  const occurrences = new Map<string, number>();
  for (const row of known.values()) {
    occurrences.set(row.text, (occurrences.get(row.text) ?? 0) + 1);
  }
  const accepted: EditorRow[] = [];
  let section: EditorRow[] = [];
  let anchored = false;
  for (const row of incoming) {
    const previous = known.get(row.line);
    const conflicts = previous !== undefined && previous.text !== row.text;
    if (conflicts || (section.length && section[section.length - 1].line + 1 !== row.line)) {
      if (anchored) accepted.push(...section);
      section = [];
      anchored = false;
    }
    if (conflicts) continue;
    section.push(row);
    if (previous && row.text.trim() && occurrences.get(row.text) === 1) anchored = true;
  }
  if (anchored) accepted.push(...section);
  return accepted;
}

export function collectEditorPage(current: EditorCollection, page: EditorPage, readingCode = false): EditorCollection {
  const { firstLine, lastLine } = page;
  if (!Number.isSafeInteger(firstLine) || !Number.isSafeInteger(lastLine) || firstLine < 1 || lastLine < firstLine) return current;

  const rows = new Map(current.rows.map(row => [row.line, row]));
  const incoming = (readEditorRows(page.rows) ?? []).filter(row => row.line >= firstLine && row.line <= lastLine)
    .sort((a, b) => a.line - b.line);
  const hasConflict = incoming.some(row => rows.has(row.line) && rows.get(row.line)?.text !== row.text);
  const accepted = hasConflict ? anchoredRows(rows, incoming) : incoming;
  if (!accepted.length) return current;

  let characters = current.rows.reduce((total, row) => total + row.text.length + 1, 0);
  let changed = false;
  for (const row of accepted) {
    if (rows.has(row.line) || rows.size >= editorRowLimit) continue;
    const nextCharacters = characters + row.text.length + 1;
    if (nextCharacters > (readingCode ? sourceLimit : templateLimit) + 1) continue;
    rows.set(row.line, row);
    characters = nextCharacters;
    changed = true;
  }
  if (!rows.size) return current;

  const merged = changed ? [...rows.values()].sort((a, b) => a.line - b.line) : current.rows;
  const mode = current.mode === "unknown" ? page.mode : current.mode;
  const highest = merged[merged.length - 1].line;
  const through = Math.max(highest, current.observedThrough ?? 0, hasConflict ? 0 : lastLine);
  const observedThrough = through > highest ? through : undefined;
  // An earlier viewport or a disputed frame cannot mark a new end.
  const endLine = !hasConflict && page.atEnd && lastLine === through && accepted.some(row => row.line === lastLine) ? lastLine
    : current.endLine === through ? current.endLine : undefined;

  const observedFrom = readingCode ? Math.min(current.observedFrom ?? firstLine, firstLine) : undefined;
  if (!changed && observedFrom === current.observedFrom && mode === current.mode && endLine === current.endLine && observedThrough === current.observedThrough) return current;
  return { rows: merged, mode, endLine, observedThrough, ...(readingCode && { observedFrom }), frames: current.frames + Number(changed) };
}

export function formatLineRange(first: number, last: number) {
  return first === last ? String(first) : `${first}–${last}`;
}

function allObservedLinesCaptured(collection: EditorCollection) {
  return (collection.observedThrough ?? 0) <= collection.rows.length &&
    (collection.endLine ?? 0) <= collection.rows.length &&
    collection.rows.every((row, index) => row.line === index + 1);
}

export function editorGapMessage(collection: EditorCollection, readingCode = false): string {
  const ranges: string[] = [];
  let expected = collection.observedFrom ?? 1;
  for (const { line } of collection.rows) {
    if (line > expected) ranges.push(formatLineRange(expected, line - 1));
    expected = line + 1;
  }
  const through = collection.observedThrough ?? collection.endLine;
  if (through !== undefined && through >= expected) ranges.push(formatLineRange(expected, through));
  if (!ranges.length) return "";
  const more = ranges.length > 4 ? `等 ${ranges.length} 处` : "";
  const missing = `第 ${ranges.slice(0, 4).join("、")} 行${more}`;
  return readingCode ? `未读清${missing}，可补拍或交给 AI 推测。` : `编辑器${missing}未读清，可点「强制解题」或补拍。`;
}

export function editorCoverage(collection: EditorCollection, confirmedEnd: boolean): EditorCoverage {
  const last = collection.rows.at(-1)?.line;
  if (!last) return collection.observedThrough ? "partial" : "not_visible";
  return allObservedLinesCaptured(collection) && (confirmedEnd || last === collection.endLine) ? "complete" : "partial";
}

export function editorTemplate(collection: EditorCollection) {
  // Only a photographed, numbered blank row is a blank line. Never pad gaps.
  if (!allObservedLinesCaptured(collection)) return "";
  const template = collection.rows.map(row => row.text).join("\n");
  return template.length <= templateLimit ? template : "";
}
