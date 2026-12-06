import type { EditorCoverage, EditorMode } from "./editor-template";

export const editorRowLimit = 4000;
const templateLimit = 16_000;

export type EditorRow = { line: number; text: string };
export type EditorCollection = { rows: EditorRow[]; mode: EditorMode; frames: number; endLine?: number };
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

export function collectEditorPage(current: EditorCollection, page: EditorPage): EditorCollection {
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
    if (nextCharacters > templateLimit + 1) continue;
    rows.set(row.line, row);
    characters = nextCharacters;
    changed = true;
  }
  if (!rows.size) return current;

  const merged = changed ? [...rows.values()].sort((a, b) => a.line - b.line) : current.rows;
  const mode = current.mode === "unknown" ? page.mode : current.mode;
  const highest = merged[merged.length - 1].line;
  // An earlier viewport or a disputed frame cannot mark a new end.
  const endLine = !hasConflict && page.atEnd && lastLine === highest && accepted.some(row => row.line === lastLine) ? lastLine
    : current.endLine === highest ? current.endLine : undefined;

  if (!changed && mode === current.mode && endLine === current.endLine) return current;
  return { rows: merged, mode, endLine, frames: current.frames + Number(changed) };
}

export function editorCoverage(collection: EditorCollection, confirmedEnd: boolean): EditorCoverage {
  const last = collection.rows.at(-1)?.line;
  if (!last) return "not_visible";
  return last === collection.rows.length && (confirmedEnd || last === collection.endLine) ? "complete" : "partial";
}

export function editorTemplate(collection: EditorCollection) {
  const last = collection.rows.at(-1)?.line ?? 0;
  const length = last - 1 + collection.rows.reduce((total, row) => total + row.text.length, 0);
  if (length > templateLimit) return "";
  // Keep the observed text at the original positions, even for a partial template.
  const lines = Array<string>(last).fill("");
  for (const row of collection.rows) lines[row.line - 1] = row.text;
  return lines.join("\n");
}
