import { proseKey } from "./statement-verification";
import type { LocatedRow } from "./editor-image-rows";
import type { EditorRow } from "./editor-collection";

export type Box = [number, number, number, number];
export type Conflict = { key: string; old: string; incoming: string; box?: Box; line?: number; data?: boolean };
type Piece = { text: string; start: number; anchor: string; scope: string; row: number; data: boolean };
type Change = Conflict & { before: Piece; after: Piece };

function parseBox(raw: unknown): Box | undefined {
  if (typeof raw !== "string" || !/^\d{1,4}(?:\s*,\s*\d{1,4}){3}$/.test(raw)) return;
  const b = raw.split(",").map(Number) as Box;
  if (b.some(n => n > 1000) || b[2] <= b[0] || b[3] <= b[1] || b[3] - b[1] > 360) return;
  return b;
}

function pieces(source: string) {
  const result: Piece[] = [];
  let scope = "", sample = "", field = "", index = 0, row = -1;
  for (const m of source.matchAll(/[^\n]+/g)) {
    if (!m[0].trim()) continue;
    row++;
    let text = m[0], start = m.index;
    const example = /^\s*(?:示例|样例|example|sample)\s*(\d+)\s*[:：]?\s*$/i.exec(text);
    if (example) { sample = "sample" + example[1]; field = ""; scope = sample; continue; }
    const section = /^\s*(描述|题目描述|输入描述|输出描述|约束|输入格式|输出格式|constraints|description|input format|output format)\s*[:：]?\s*$/i.exec(text);
    if (section) { scope = proseKey(section[1]); sample = ""; field = ""; continue; }
    if (sample) {
      const label = /^\s*(输入|输出|input|output)\s*[:：] ?/i.exec(text);
      if (label) { field = label[1].toLowerCase(); index = 0; text = text.slice(label[0].length); start += label[0].length; }
      if (/^\s*(说明|解释|explanation)\s*[:：]/i.test(text)) field = "";
      if (!text) continue;
      if (field) {
        result.push({ text, start, anchor: sample + "/" + field + "/" + (++index), scope, row, data: true });
        continue;
      }
    }
    let rule = "";
    for (const [i, s] of Array.from(text.matchAll(/[^。！？!?]+[。！？!?]*|[。！？!?]+/gu)).entries()) {
      const needle = s[0].trim();
      if (!needle) continue;
      if (i === 0) {
        const num = /^[\s•●▪*-]*(?:(操作|步骤|operation|step)\s*)?(\d+|[A-H])\s*[:：.)）、]\s*/i.exec(needle);
        if (num) rule = (num[1] ?? "item") + num[2];
      }
      result.push({ text: needle, start: start + s.index + s[0].indexOf(needle),
        anchor: rule ? scope + "/" + rule + "/" + i : "", scope, row, data: false });
    }
  }
  return result;
}

function grams(key: string) {
  const pairs = new Set<string>();
  for (let i = 1; i < key.length; i++) pairs.add(key.slice(i - 1, i + 1));
  return pairs;
}

function score(left: Set<string>, right: Set<string>) {
  let both = 0;
  for (const pair of left) if (right.has(pair)) both++;
  return 2 * both / (left.size + right.size || 1);
}

export function statementConflicts(current: string, frame: string, boxes: unknown): Change[] {
  if (!current || current === frame) return [];
  const old = pieces(current).map(p => ({ ...p, norm: p.data ? p.text : proseKey(p.text), grams: grams(proseKey(p.text)) }));
  const anchors = new Map(old.filter(p => p.anchor).map(p => [p.anchor, p]));
  const used = new Set<number>();
  const changes: Change[] = [];
  const locations = Array.isArray(boxes) && boxes.length === frame.split("\n").filter(s => s.trim()).length ? boxes : [];
  for (const after of pieces(frame)) {
    const norm = after.data ? after.text : proseKey(after.text);
    let before = anchors.get(after.anchor);
    if (!before && after.anchor && !after.scope && !after.data) {
      // Scrolling often removes the section heading while its numbered rules remain visible.
      const matches = old.filter(p => p.anchor.endsWith(after.anchor));
      if (matches.length === 1) before = matches[0];
    }
    if (!before && !after.data) {
      const options = old.filter(p => !p.data && (!p.scope || !after.scope || p.scope === after.scope) &&
        (!p.anchor || !after.anchor || p.anchor === after.anchor));
      if (options.some(p => p.norm === norm)) continue;
      if (norm.length < 5) continue;
      const pairs = grams(norm);
      const near = options.map(p => ({ p, similarity: score(p.grams, pairs) })).sort((a,b) => b.similarity - a.similarity);
      if (near[0]?.similarity >= .72 && near[0].similarity - (near[1]?.similarity ?? 0) >= .08) before = near[0].p;
    }
    if (!before || before.norm === norm || used.has(before.start)) continue;
    // A cut-off prose line can legitimately grow as the page scrolls.
    if (!after.data && ((norm.startsWith(before.norm) && !/\d$/.test(before.norm)) ||
        (before.norm.startsWith(norm) && !/\d$/.test(norm)))) continue;
    used.add(before.start);
    changes.push({ key: before.anchor || before.scope + "@" + before.start, old: before.text, incoming: after.text,
      before, after, box: parseBox(locations[after.row]), data: after.data });
  }
  return changes;
}

export function applyStatementChoices(current: string, frame: string, changes: Change[], accepted: Set<Conflict>) {
  function apply(source: string, patches: { at: number; old: string; text: string }[]) {
    for (const p of patches.sort((a,b) => b.at - a.at)) {
      if (source.slice(p.at, p.at + p.old.length) === p.old) source = source.slice(0, p.at) + p.text + source.slice(p.at + p.old.length);
    }
    return source;
  }
  return { current: apply(current, changes.filter(c => accepted.has(c)).map(c => ({ at: c.before.start, old: c.old, text: c.incoming }))),
    frame: apply(frame, changes.filter(c => !accepted.has(c)).map(c => ({ at: c.after.start, old: c.incoming, text: c.old }))) };
}

export function editorConflicts(current: EditorRow[], incoming: LocatedRow[]): Conflict[] {
  const old = new Map(current.map(r => [r.line, r.text]));
  return incoming.flatMap((r, i) => {
    const prior = old.get(r.line);
    if (prior === undefined || prior === r.text) return [];
    const pitch = (other?: LocatedRow) => other ? Math.abs((other.gutterY - r.gutterY) / (other.line - r.line)) : 30;
    const half = Math.max(4, Math.min(38, Math.min(pitch(incoming[i-1]), pitch(incoming[i+1])) * .49));
    return [{ key: "line" + r.line, old: prior, incoming: r.text, line: r.line,
      box: [0, Math.max(0, Math.min(r.gutterY, r.codeY < 0 ? r.gutterY : r.codeY) - half), 1000,
        Math.min(1000, Math.max(r.gutterY, r.codeY) + half)] as Box }];
  });
}

type ReviewItem = { slot: number; line: number; text: string };
export async function chooseConflicts(scope: string, changes: Conflict[], cache: Map<string, string>,
  review: (pending: Conflict[]) => Promise<unknown>) {
  const accepted = new Set<Conflict>();
  const pending: Conflict[] = [];
  const pairKey = (c: Conflict) => JSON.stringify([scope, c.key, ...[c.old, c.incoming].sort()]);
  for (const change of changes) {
    const decided = cache.get(pairKey(change));
    if (decided === change.incoming) accepted.add(change);
    else if (decided === undefined && change.box && pending.length < 32) pending.push(change);
  }
  if (!pending.length) return accepted;
  const result = await review(pending);
  if (!Array.isArray(result)) return accepted;
  for (const [i, c] of pending.entries()) {
    const matches = result.filter((r): r is ReviewItem => r && r.slot === i+1 && r.line === (c.line ?? 0) && typeof r.text === "string");
    if (matches.length !== 1) continue;
    const literal = matches[0].text;
    const observed = c.line || c.data ? [literal, ...(!c.line ? literal.split("\n") : [])] :
      [literal, ...literal.split("\n"), ...pieces(literal).map(p => p.text)].map(proseKey);
    const eq = (text: string) => observed.includes(c.line || c.data ? text : proseKey(text));
    const confirmsNew = eq(c.incoming), confirmsOld = eq(c.old);
    if (confirmsNew === confirmsOld) continue;
    if (confirmsNew) accepted.add(c);
    if (cache.size >= 512) cache.delete(cache.keys().next().value!);
    cache.set(pairKey(c), confirmsNew ? c.incoming : c.old);
  }
  return accepted;
}
