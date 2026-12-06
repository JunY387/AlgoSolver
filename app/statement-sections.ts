type Block = { key: string; heading: string; body: string };

const sectionNames = new Map<string, string>([
  ["描述", "description"], ["题目", "description"], ["题面", "description"], ["题干", "description"],
  ["题目描述", "description"], ["问题描述", "description"], ["description", "description"],
  ["输入描述", "input"], ["输入格式", "input"], ["输入说明", "input"], ["input description", "input"], ["input format", "input"],
  ["输出描述", "output"], ["输出格式", "output"], ["输出说明", "output"], ["output description", "output"], ["output format", "output"],
  ["约束", "constraints"], ["数据范围", "constraints"], ["constraints", "constraints"],
]);
const namedSection = /^[ \t]*(题目描述|问题描述|描述|题目|题面|题干|输入描述|输入格式|输入说明|输出描述|输出格式|输出说明|约束|数据范围|description|(?:input|output) (?:description|format)|constraints)[ \t]*(?:[:：][ \t]*|$)/iu;
const numberedRule = /^[ \t]*(?:[•●▪◦‣·*][ \t]*|[-–][ \t]+)?(操作|步骤)[ \t]*([0-9０-９]+)[ \t]*(?:[:：.．、)）][ \t]*|$)/u;
const numberedExample = /^[ \t]*(?:输入输出)?(?:示例|样例|example|sample)[ \t]*[#＃]?[ \t]*([0-9０-９]+)[ \t]*(?:[:：.．、][ \t]*|$)/iu;

const unnumberedExample = /^[ \t]*(?:(?:原始|输入输出)?(?:示例|样例)|example|sample)[ \t]*(?:[:：][ \t]*|$)/iu;

function separateExampleNote(block: Block): Block[] {
  if (!block.key.startsWith("example:")) return [block];
  for (const gap of block.body.matchAll(/\r?\n[ \t]*\r?\n/g)) {
    const start = gap.index + gap[0].length;
    const nextLine = block.body.slice(start).split(/\r?\n/, 1)[0].trim();
    if (!/[\p{L}].{7,}[。！？.!?]$/u.test(nextLine) ||
        /^(?:样例|示例|说明|解释|解析|输入|输出|note\b|explanation\b|input\b|output\b)/iu.test(nextLine)) continue;
    const prior = block.body.slice(0, gap.index).trimEnd().split(/\r?\n/).at(-1)?.trim() ?? "";
    if (!prior || /\p{Script=Han}/u.test(prior.replace(/^(?:输入|输出)[：:]\s*/u, ""))) continue;
    return [{ ...block, body: block.body.slice(0, start) }, { key: "", heading: "", body: block.body.slice(start) }];
  }
  return [block];
}

function freeParagraphs(block: Block): Block[] {
  if (block.key) return [block];
  const parts: Block[] = [];
  let start = 0;
  for (const gap of block.body.matchAll(/\r?\n[ \t]*\r?\n/g)) {
    const end = gap.index + gap[0].length;
    if (!block.body.slice(start, gap.index).trim() || !block.body.slice(end).trim()) continue;
    parts.push({ key: "", heading: "", body: block.body.slice(start, end) });
    start = end;
  }
  return [...parts, { ...block, body: block.body.slice(start) }];
}

// OCR can place invisible separators and typographic spacing inside a heading. Compare
// that spelling only and keep offsets into the untouched source for rendering.
function headingText(raw: string) {
  const ends: number[] = [0];
  let text = "";
  for (const match of raw.matchAll(/[\p{Cf}\p{Zs}\t]+|[^\p{Cf}\p{Zs}\t]/gu)) {
    const part = match[0];
    const end = match.index + part.length;
    if (/^[\p{Cf}\p{Zs}\t]/u.test(part)) {
      if (/^[\p{Cf}]+$/u.test(part) ||
          (/\p{Script=Han}$/u.test(text) && /^\p{Script=Han}/u.test(raw.slice(end)))) continue;
      text += " ";
      ends.push(end);
    } else {
      text += part;
      for (let i = 0; i < part.length; i++) ends.push(match.index + i + 1);
    }
  }
  return { text, ends };
}

const sampleField = /^[ \t\u3000]*(?:样例|示例)?(输入|输出|input|output)[ \t\u3000]*[:：]/iu;
const sampleComment = /^[ \t\u3000]*(?:样例说明|说明|解释|备注|explanation|note)[ \t\u3000]*[:：]/iu;
const sampleLine = /([^\r\n\u0085\u2028\u2029]*)(?:\r\n|[\r\n\u0085\u2028\u2029]|$)/gu;

function fieldValues(text: string) {
  const rows: { value: string; end: number }[] = [];
  for (const line of text.matchAll(sampleLine)) {
    if (!line[0]) continue;
    let value = line[1];
    if (line.index === 0) {
      const label = sampleField.exec(value);
      if (!label) break;
      value = value.slice(label[0].length).replace(/^[ \t\u3000]/u, "");
      if (!value) continue;
    }
    rows.push({ value, end: line.index + line[1].length });
  }
  while (rows.at(-1)?.value === "") rows.pop();
  return rows;
}

// A cropped view can start at “输入：” or “输出：”, below the numbered sample title.
// Compare a whole labelled sequence, never individual occurrences of a data value.
function cleanRepeatedSampleFields(block: Block, onConflict?: Block) {
  if (!block.key.startsWith("example:")) return block;
  const starts: { at: number; field: string }[] = [{ at: 0, field: "" }];
  for (const line of block.body.matchAll(sampleLine)) {
    const label = sampleField.exec(line[1]);
    if (label || sampleComment.test(line[1])) {
      const name = label?.[1].toLowerCase() ?? "";
      starts.push({ at: line.index, field: name === "input" ? "输入" : name === "output" ? "输出" : name });
    }
  }
  const seen = new Map<string, number>();
  const pieces: string[] = [];
  for (const [i, { at, field }] of starts.entries()) {
    const text = block.body.slice(at, starts[i + 1]?.at);
    const previous = seen.get(field);
    if (field && previous !== undefined) {
      const old = fieldValues(pieces[previous]);
      const next = fieldValues(text);
      const length = Math.min(old.length, next.length);
      if (length && old.slice(0, length).every((r, j) => r.value === next[j].value)) {
        if (next.length > old.length) pieces[previous] = pieces[previous].slice(0, old[length - 1].end) + text.slice(next[length - 1].end);
        continue;
      }
      if (!next.length) continue;
      if (!old.length) { pieces[previous] = text; continue; }
      if (onConflict) return onConflict;
    }
    if (field && previous === undefined) seen.set(field, pieces.length);
    pieces.push(text);
  }
  return { ...block, body: pieces.join("") };
}

function splitBlocks(raw: string) {
  const blocks: Block[] = [];
  let lastBody = 0;
  let ruleScope = "";
  let unnumbered = 0;
  let current: Block = { key: "", heading: "", body: "" };
  for (const match of raw.matchAll(/[^\r\n\u0085\u2028\u2029]+/gu)) {
    const source = match[0];
    const { text: line, ends } = headingText(source);
    const section = namedSection.exec(line);
    const example = numberedExample.exec(line);
    const anonymous = unnumberedExample.exec(line);
    // Explanations inside examples can contain their own numbered steps.
    const rule = !current.key.startsWith("example:") ? numberedRule.exec(line) : null;
    const heading = section ?? example ?? anonymous ?? rule;
    if (!heading) continue;
    const sectionKey = section ? sectionNames.get(section[1].toLowerCase())! : undefined;
    if (sectionKey) ruleScope = sectionKey === "description" ? "" : sectionKey + "/";
    const key = sectionKey ?? (example ? "example:" + example[1].normalize("NFKC")
      : anonymous ? "example:unnumbered:" + ++unnumbered : ruleScope + rule![1] + ":" + rule![2].normalize("NFKC"));
    current.body = raw.slice(lastBody, match.index);
    if (current.key || current.body) blocks.push(current);
    const end = ends[heading[0].length];
    current = { key, heading: source.slice(0, end), body: "" };
    lastBody = match.index + end;
  }
  current.body = raw.slice(lastBody);
  if (current.key || current.body) blocks.push(current);
  return blocks.map(block => cleanRepeatedSampleFields(block)).flatMap(separateExampleNote).flatMap(freeParagraphs);
}

function printBlocks(blocks: Block[]) {
  let result = "";
  for (const block of blocks) {
    if (result && !/[\r\n\u0085\u2028\u2029]$/.test(result) && !/^[\r\n\u0085\u2028\u2029]/.test(block.heading + block.body)) result += "\n";
    result += block.heading + block.body;
  }
  return result;
}

// Compare layout-normalized text while retaining the exact offsets into the observed characters.
// In particular, two sample values on separate lines are different from two values on one line.
function comparable(raw: string) {
  let key = "";
  const ends: number[] = [];
  let gap = "";
  let gapEnd = 0;
  for (const match of raw.matchAll(/\s+|\^\{\d+\}|[⁰¹²³⁴⁵⁶⁷⁸⁹]+|\\(?:leq|geq)(?![a-z])|[^\s]/gu)) {
    const ch = match[0];
    const end = match.index + ch.length;
    if (/^\s/u.test(ch)) {
      gap = ch;
      gapEnd = end;
      continue;
    }
    let normalized = ch.replace(/[！-～]/g, char => String.fromCharCode(char.charCodeAt(0) - 0xfee0));
    if (/^[⁰¹²³⁴⁵⁶⁷⁸⁹]+$/u.test(ch)) normalized = "^" + [...ch].map(d => "⁰¹²³⁴⁵⁶⁷⁸⁹".indexOf(d)).join("");
    else if (/^\^\{\d+\}$/.test(ch)) normalized = "^" + ch.slice(2, -1);
    else if (ch === "≤" || ch === "\\leq") normalized = "<=";
    else if (ch === "≥" || ch === "\\geq") normalized = ">=";
    else if (ch === "。") normalized = ".";
    else if (ch === "、") normalized = ",";
    else if (ch === "−") normalized = "-";
    if (gap && /[A-Za-z0-9_]$/.test(key) && /^[A-Za-z0-9_]/.test(normalized)) {
      key += /[\r\n]/.test(gap) ? "\n" : " ";
      ends.push(gapEnd);
    }
    gap = "";
    key += normalized;
    for (let i = 0; i < normalized.length; i++) ends.push(end);
  }
  return { key, ends };
}

function extendBlock(known: Block, observed: string, allowSuffix: boolean) {
  if (!observed.trim()) return;
  if (!known.body.trim()) { known.body = observed; return; }
  const old = comparable(known.body);
  const next = comparable(observed);
  if (old.key.includes(next.key)) return;
  let overlap = 0;
  if (next.key.startsWith(old.key)) overlap = old.key.length;
  else if (allowSuffix) {
    // An overlapping scroll can start in the middle of a sentence. A short word, number or
    // punctuation sequence cannot establish which occurrence in the statement we are seeing.
    for (let count = Math.min(old.key.length - 1, next.key.length - 1); count >= 12; count--) {
      const prefix = next.key.slice(0, count);
      if (old.key.endsWith(prefix) && old.key.indexOf(prefix) === old.key.length - count &&
          (prefix.match(/[\p{L}\p{N}]/gu)?.length ?? 0) >= 8) { overlap = count; break; }
    }
  }
  if (!overlap || overlap === next.key.length) return;
  if (known.key.startsWith("example:") && /[A-Za-z0-9_.]/.test(next.key[overlap - 1]) &&
      /^[ \t]+[A-Za-z0-9_.]/u.test(observed.slice(next.ends[overlap - 1]))) return;
  // An ending "10" may be reread as "100". This is a conflicting token, not a longer paragraph.
  if (/[A-Za-z0-9_.]/.test(next.key[overlap - 1]) && /[A-Za-z0-9_.]/.test(next.key[overlap])) return;
  known.body = known.body.slice(0, old.ends.at(-1)) + observed.slice(next.ends[overlap - 1]);
}

function mergeRuleNotes(known: Block, observed: string, mergeFree: (oldText: string, incoming: string) => string) {
  if (!/(?:操作|步骤):[0-9]+$/.test(known.key)) return;
  const boundary = /\r?\n[ \t]*\r?\n/;
  const old = boundary.exec(known.body);
  const next = boundary.exec(observed);
  if (!old || !next) return;
  const first = known.body.slice(0, old.index);
  if (!/[。.!?！？;；]$/u.test(first.trimEnd()) ||
      comparable(first).key !== comparable(observed.slice(0, next.index)).key) return;
  const end = old.index + old[0].length;
  const oldNotes = known.body.slice(end);
  const newNotes = observed.slice(next.index + next[0].length);
  if (!oldNotes.trim() || !newNotes.trim()) return;
  const merged = mergeFree(oldNotes, newNotes);
  const notes = merged === oldNotes + "\n" + newNotes ? oldNotes + next[0] + newNotes : merged;
  known.body = known.body.slice(0, end) + notes;
}

function indexedBlocks(raw: string) {
  const result: Block[] = [];
  const known = new Map<string, Block>();
  for (const block of splitBlocks(raw)) {
    const previous = block.key ? known.get(block.key) : undefined;
    if (previous) {
      extendBlock(previous, block.body, false);
    } else {
      if (block.key) known.set(block.key, block);
      result.push(block);
    }
  }
  return { result, known };
}

export function cleanNamedStatementBlocks(raw: string) {
  return printBlocks(indexedBlocks(raw).result);
}

export function reconcileNamedStatementBlocks(current: string, frame: string, mergeFree: (oldText: string, incoming: string) => string) {
  const { result, known } = indexedBlocks(current);
  const observed = indexedBlocks(frame).result;
  const last = result.at(-1);
  const first = observed[0];
  let handledFields = false;
  if (last?.key.startsWith("example:") && first && !first.key && sampleField.test(first.body.trimStart())) {
    // The title scrolled away. Keep the sample's accepted values if another read of the
    // same input/output label disagrees, or append only its genuinely new trailing rows.
    const seam = /[\r\n\u0085\u2028\u2029]$/.test(last.body) ? "" : "\n";
    last.body = cleanRepeatedSampleFields({ ...last, body: last.body + seam + first.body }, last).body;
    observed.shift();
    handledFields = true;
  }
  if (!observed.length) return handledFields ? printBlocks(result) : undefined;
  if (!current.trim() && observed.filter(block => block.key.startsWith("example:unnumbered:")).length > 1) return printBlocks(observed);
  if (!known.size || !observed.some(block => block.key && known.has(block.key))) {
    return handledFields ? cleanNamedStatementBlocks(mergeFree(printBlocks(result), printBlocks(observed))) : undefined;
  }

  function locate(block: Block) {
    if (block.key) return known.get(block.key);
    const key = comparable(block.body).key;
    return key ? result.find(part => !part.key && comparable(part.body).key === key) : undefined;
  }

  // Existing anchors delimit the region observed in this frame. Re-reading the top of the
  // statement cannot insert a newly invented introduction above an already accepted rule.
  let previous: Block | undefined;
  for (const [i, block] of observed.entries()) {
    const match = locate(block);
    if (match) {
      const before = match.body;
      extendBlock(match, block.body, !block.key.startsWith("example:"));
      if (before === match.body) mergeRuleNotes(match, block.body, mergeFree);
      previous = match;
      continue;
    }
    const next = observed.slice(i + 1).map(locate).find(item => item !== undefined);
    const nextIndex = next ? result.indexOf(next) : result.length;
    if (!block.key && i === 0) {
      // A partial first paragraph may complete the section immediately above the next known heading.
      const prior = result[nextIndex - 1];
      if (prior) extendBlock(prior, block.body, !prior.key.startsWith("example:"));
      continue;
    }
    if (previous && result.indexOf(previous) >= nextIndex) continue;
    result.splice(nextIndex, 0, block);
    if (block.key) known.set(block.key, block);
    previous = block;
  }
  return printBlocks(result);
}
