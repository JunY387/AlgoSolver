import { readEditorRows, type EditorRow } from "./editor-collection";

export type LocatedRow = EditorRow & { gutterY: number; codeY: number };

function validY(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= 1000;
}

// Y is a center on the full photo, in thousandths of its height. The empty-line
// sentinel is not a position. Measure the first visual line of wrapped source.
function rowTolerances(rows: LocatedRow[]) {
  const pitches: number[] = [];
  for (let i = 1; i < rows.length; i++) {
    const gap = rows[i].line - rows[i - 1].line;
    if (gap >= 1 && gap <= 4) pitches.push((rows[i].gutterY - rows[i - 1].gutterY) / gap);
  }
  pitches.sort((a, b) => a - b);
  // Longer gaps often contain soft wraps. Use a lower quartile, capped locally
  // so that even in a densely packed part the neighboring row is out of range.
  const pitch = pitches.length ? pitches[Math.floor((pitches.length - 1) / 4)] : 6;
  return rows.map((row, i) => {
    const above = i > 0 ? row.gutterY - rows[i - 1].gutterY : Infinity;
    const below = i + 1 < rows.length ? rows[i + 1].gutterY - row.gutterY : Infinity;
    return Math.min(10, 0.4 * Math.min(pitch, above, below));
  });
}

export function readLocatedRows(value: unknown): LocatedRow[] {
  const texts = readEditorRows(value);
  if (!texts || !Array.isArray(value)) return [];
  const confirmed = new Map(texts.map(row => [row.line, row.text]));
  const located = new Map<number, LocatedRow>();
  const disputed = new Set<number>();
  for (const item of value) {
    if (!item || typeof item !== "object") continue;
    const { line, text, gutterY, codeY } = item;
    if (typeof text !== "string" || confirmed.get(line) !== text || !validY(gutterY) ||
        (text.trim() ? !validY(codeY) : codeY !== -1)) continue;
    const previous = located.get(line);
    if (previous && (previous.gutterY !== gutterY || previous.codeY !== codeY)) disputed.add(line);
    located.set(line, { line, text, gutterY, codeY });
  }

  const rows = [...located.values()].filter(row => !disputed.has(row.line)).sort((a, b) => a.line - b.line);
  // A pair in inverted order does not tell us which reading is wrong. Exclude
  // both before using the remaining gutter observations as anchors.
  const ordered = rows.filter((row, i) =>
    (i === 0 || row.gutterY > rows[i - 1].gutterY) &&
    (i === rows.length - 1 || row.gutterY < rows[i + 1].gutterY));
  if (ordered.some((row, i) => i > 0 && row.gutterY <= ordered[i - 1].gutterY)) return [];
  const tolerance = rowTolerances(ordered);
  return ordered.filter((row, i) => row.codeY === -1 || Math.abs(row.gutterY - row.codeY) <= tolerance[i]);
}

type RowMatch = { row: LocatedRow; witness: LocatedRow; tolerance: number };

function aligned(match: RowMatch, shift: number) {
  const { row, witness, tolerance } = match;
  const guttersMatch = Math.abs(witness.gutterY - row.gutterY - shift) <= tolerance;
  const codeMatches = row.codeY === -1 || Math.abs(witness.codeY - row.codeY - shift) <= tolerance;
  return guttersMatch && codeMatches;
}

function uniqueLines(rows: LocatedRow[]) {
  const seen = new Set<string>();
  const repeated = new Set<string>();
  for (const row of rows) {
    if (seen.has(row.text)) repeated.add(row.text);
    seen.add(row.text);
  }
  return new Set([...seen].filter(text => text.trim().length >= 5 && !repeated.has(text)));
}

// Both reads examine the same photo. Recover a common coordinate-origin bias
// only when distinct, independently transcribed, numbered code lines demonstrate it.
// An isolated displacement or a group of identical lines cannot establish a shift.
function measuredShift(matches: RowMatch[], primary: LocatedRow[], independent: LocatedRow[]) {
  const firstUnique = uniqueLines(primary);
  const secondUnique = uniqueLines(independent);
  const anchors = matches.filter(({ row }) => firstUnique.has(row.text) && secondUnique.has(row.text));
  if (anchors.length < 3) return 0;

  const deltas = anchors.map(({ row, witness }) => witness.gutterY - row.gutterY).sort((a, b) => a - b);
  const middle = Math.floor(deltas.length / 2);
  const shift = deltas.length % 2 ? deltas[middle] : (deltas[middle - 1] + deltas[middle]) / 2;
  const supporting = anchors.filter(match => aligned(match, shift));
  if (supporting.length < Math.max(3, Math.ceil(anchors.length * 0.75)) ||
      supporting.length <= anchors.filter(match => aligned(match, 0)).length) return 0;

  // Do not extrapolate a large offset from a tightly clustered group of glyphs.
  const span = supporting[supporting.length - 1].row.gutterY - supporting[0].row.gutterY;
  return Math.abs(shift) <= Math.min(100, span) ? shift : 0;
}

export function agreeOnRowPositions(first: LocatedRow[], second: LocatedRow[]): Set<number> {
  const primary = readLocatedRows(first);
  const independent = readLocatedRows(second);
  const primaryTolerance = rowTolerances(primary);
  const secondTolerance = rowTolerances(independent);
  const byLine = new Map(independent.map((row, i) => [row.line, { row, tolerance: secondTolerance[i] }]));
  const matches: RowMatch[] = [];
  for (const [i, row] of primary.entries()) {
    const other = byLine.get(row.line);
    if (other?.row.text === row.text) {
      matches.push({ row, witness: other.row, tolerance: Math.min(primaryTolerance[i], other.tolerance) });
    }
  }
  const shift = measuredShift(matches, primary, independent);
  return new Set(matches.filter(match => aligned(match, shift)).map(match => match.row.line));
}
