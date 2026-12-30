import { editorRowLimit, sourceLimit } from "./editor-collection";

export type JoinDecision =
  | { kind: "merged" | "weak"; lines: string[]; overlap: number; edge: "start" | "end" }
  | { kind: "duplicate" | "ambiguous" | "disjoint" | "limit" };

// A partial transcription with dropped rows cannot be aligned safely. Reject
// the entire page on malformed data rather than filtering individual entries.
export function readDocumentLines(value: unknown): string[] | null {
  if (!Array.isArray(value) || value.length < 1 || value.length > 400) return null;
  let length = value.length - 1;
  const result: string[] = [];
  for (const line of value) {
    if (typeof line !== "string" || line.length > 16_000 || /[\r\n\u0085\u2028\u2029]/u.test(line)) return null;
    length += line.length;
    if (length > sourceLimit) return null;
    result.push(line);
  }
  return result.some(line => line.trim()) ? result : null;
}

function fits(lines: readonly string[]) {
  return lines.length <= editorRowLimit &&
    lines.reduce((length, line) => length + line.length, lines.length - 1) <= sourceLimit;
}

function match(a: string[], startA: number, b: string[], startB: number, length: number) {
  for (let i = 0; i < length; i++) {
    if (a[startA + i] !== b[startB + i]) return false;
  }
  return true;
}

// Count overlapping occurrences too. Two copies are enough to disqualify a seam.
function occurrences(lines: string[], block: string[]) {
  let count = 0;
  for (let i = 0; i + block.length <= lines.length; i++) {
    if (match(lines, i, block, 0, block.length) && ++count === 2) break;
  }
  return count;
}

function distinctive(line: string) {
  // Braces, numbers, standalone flow keywords and layout marks recur in unrelated blocks.
  if (/^(?:return|pass|break|continue|else|try|finally|end|done|default|true|false|null|none)\s*[:;{}]*$/iu.test(line)) return false;
  return /\p{L}/u.test(line) && /[\p{L}\p{N}].*[\p{L}\p{N}]/u.test(line);
}

export function joinDocument(current: readonly string[], incoming: readonly string[]): JoinDecision {
  if (!current.length || !incoming.length) return { kind: "disjoint" };
  if (!fits(current) || !fits(incoming)) return { kind: "limit" };

  const a = current.map(line => line.trimEnd());
  const b = incoming.map(line => line.trimEnd());
  if (occurrences(a, b)) return { kind: "duplicate" };

  // Slide the new page over the old document. Every row in the overlapping
  // interval must agree. Never stitch matching snippets across a conflicting row.
  let seam: { start: number; end: number } | undefined;
  for (let start = 1 - b.length; start < a.length; start++) {
    const end = start + b.length;
    if (start >= 0 && end <= a.length) continue; // Already checked for duplicate pages.
    const left = Math.max(0, start);
    const length = Math.min(a.length, end) - left;
    if (!match(a, left, b, left - start, length)) continue;
    if (seam) return { kind: "ambiguous" };
    seam = { start, end };
  }
  if (!seam) return { kind: "disjoint" };

  const { start, end } = seam;
  const overlap = a.slice(Math.max(0, start), Math.min(a.length, end));
  if (occurrences(a, overlap) !== 1 || occurrences(b, overlap) !== 1) return { kind: "ambiguous" };

  const nonempty = overlap.filter(Boolean);
  const anchors = new Set(nonempty.map(line => line.trimStart()).filter(distinctive));
  const strong = nonempty.length >= 3 && anchors.size >= 2;
  const bothEnds = start < 0 && end > a.length;
  if (!strong && (!anchors.size || nonempty.length > 2 || bothEnds)) return { kind: "ambiguous" };

  // Retain the old spelling and whitespace at the seam, including blank rows.
  const lines = [...incoming.slice(0, Math.max(0, -start)), ...current, ...incoming.slice(a.length - start)];
  if (!fits(lines)) return { kind: "limit" };
  return { kind: strong ? "merged" : "weak", lines, overlap: overlap.length, edge: end > a.length ? "end" : "start" };
}
