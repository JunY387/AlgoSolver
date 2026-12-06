import { cleanNamedStatementBlocks, reconcileNamedStatementBlocks } from "./statement-sections";

const statementSections = ["description", "input", "output", "examples", "constraints"] as const;
export const questionSections = [...statementSections, "template"] as const;
export type QuestionSections = Record<(typeof questionSections)[number], string>;

type Heading = { number: string; title: string };
type Fragment = Heading & { statement: string; sections: QuestionSections };

const headingPrefixes = [
  /^第\s*(\d{1,8})\s*题\s*[.、:)-]?\s*(?=\S)/u,
  /^#\s*(\d{1,8})(?=\s|[.、:)-])\s*[.、:)-]?\s*(?=\S)/u,
  // A bare number needs a list delimiter: "3.14 的近似值" has no printed ID.
  /^(\d{1,8})\s*(?:\.(?!\d)|[、:)-])\s*(?=\S)/u,
  /^((?:[A-Za-z]{1,12}(?:[ \t]*[-_][ \t]*)?|[A-Z]{1,12}[ \t]+)\d{1,8})(?:\s*[.、:)-]\s*|\s+|(?=\p{Script=Han}|[【\[]))(?=\S)/u,
];

function canonicalQuestionNumber(value: string) {
  const token = value.normalize("NFKC").trim().replace(/^题号\s*:\s*/u, "").replace(/[.、:)]$/u, "").trim()
    .replace(/^第\s*(.+?)\s*题$/u, "$1").replace(/^#\s*/u, "");
  const parts = /^(?:([a-z]{1,12})[ \t]*[-_]?[ \t]*)?(\d{1,8})$/iu.exec(token);
  return parts ? (parts[1] ?? "").toUpperCase() + parts[2].replace(/^0+(?=\d)/u, "") : "";
}

// These two readings describe the same heading within a single photo.
export function conflictingReportedNumber(printedNumber: string, report: string) {
  const reported = canonicalQuestionNumber(report);
  if (!printedNumber || !reported || printedNumber === reported) return false;
  if (/^\d/u.test(reported)) return reported !== printedNumber.replace(/^[A-Z]+/u, "");
  if (/^\d/u.test(printedNumber)) return printedNumber !== reported.replace(/^[A-Z]+/u, "");
  return true;
}

// Across separate photos, retain the full namespace to keep distinct exercises apart.
export function sameQuestionNumber(first: string, second: string) {
  return (canonicalQuestionNumber(first) || first) === (canonicalQuestionNumber(second) || second);
}

export function observedQuestionHeading(title: string) {
  const normalized = title.normalize("NFKC").trim();
  let number = "", name = normalized;
  for (const pattern of headingPrefixes) {
    const prefix = pattern.exec(normalized);
    if (!prefix) continue;
    number = canonicalQuestionNumber(prefix[1]);
    name = normalized.slice(prefix[0].length);
    break;
  }
  return { number, titleKey: name.toLowerCase().replace(/[^\p{L}\p{N}+#*/-]/gu, "") };
}

export function plainTitle(value: string) {
  return observedQuestionHeading(value).titleKey;
}

export function sameQuestionHeading(first: Heading, second: Heading) {
  if (first.number && second.number && !sameQuestionNumber(first.number, second.number)) return false;
  const title = plainTitle(first.title);
  const otherTitle = plainTitle(second.title);
  return !!title && title === otherTitle;
}

function textKey(value: string) {
  return value.normalize("NFKC").replace(/\s+/g, "");
}

const sectionHeading = /^(?:题目描述|描述|题干|输入描述|输入格式|输出描述|输出格式|约束|数据范围|示例|样例)(?::[ \t]*|\n)/u;

function passageKey(value: string) {
  return value.normalize("NFKC").replace(/\r\n?/g, "\n").split("\n")
    .map(line => line.replace(/[ \t]+/g, " ").trim()).filter(Boolean).join("\n");
}

function containsPassage(key: string, passage: string) {
  const excerpt = passage.replace(sectionHeading, "").trimStart();
  if (!excerpt) return true;
  const token = /[A-Za-z0-9_.]/;
  for (let start = key.indexOf(excerpt); start !== -1; start = key.indexOf(excerpt, start + 1)) {
    const end = start + excerpt.length;
    if (token.test(excerpt[0]) && start > 0 && token.test(key[start - 1])) continue;
    if (token.test(excerpt[excerpt.length - 1]) && end < key.length && token.test(key[end])) continue;
    return true;
  }
  return false;
}

export function withoutEditorTemplate(statement: string, template: string) {
  const text = statement.replace(/\r\n?/g, "\n").trimEnd();
  const code = template.replace(/\r\n?/g, "\n").trimEnd();
  if (!code.trim()) return text;
  if (text === code) return "";
  const trailingTemplate = "\n\n" + code;
  return text.endsWith(trailingTemplate) ? text.slice(0, -trailingTemplate.length).trimEnd() : text;
}

function statementParts({ statement, sections }: Pick<Fragment, "statement" | "sections">) {
  return [withoutEditorTemplate(statement, sections.template), ...statementSections.map(section => sections[section])]
    .filter(part => part.trim());
}

type TranscriptRow = { index: number; key: string; prose: boolean; protectedTokens: string };

const superscriptDigits = "⁰¹²³⁴⁵⁶⁷⁸⁹";
const criticalTokens = /[+-]?\d+(?:[.,]\d+)?|[<>=^%*/]|不|未|无|非|仅|至少|至多|升序|降序|插入|删除|前驱|后继|小于|大于|相等|[一二两三四五六七八九十]+(?=[个行项])|YES|NO/gu;

function transcriptRows(text: string, preserveEdges = false) {
  const normalized = text.replace(/\r\n?/g, "\n");
  const lines = (preserveEdges ? normalized : normalized.replace(/^\n+|\n+$/g, "")).split("\n");
  const rows: TranscriptRow[] = [];
  for (const [index, line] of lines.entries()) {
    let key = line.normalize("NFC")
      .replace(/[\uff01-\uff5e]/g, char => String.fromCharCode(char.charCodeAt(0) - 0xfee0))
      .replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹]+/g, digits => "^" + [...digits].map(digit => superscriptDigits.indexOf(digit)).join(""))
      .replace(/≤|<[ \t]*=/g, "<=").replace(/≥|>[ \t]*=/g, ">=").replace(/−/g, "-")
      .replace(/^\s*(?:[•●▪◦‣·*]\s*|[-–]\s+(?=\p{L}))/u, "").trim();
    if (!key) continue;

    const prose = /\p{Script=Han}/u.test(key) || /[a-z]{4}[\t ]+[a-z]{4}/i.test(key);
    if (prose) {
      // Keep delimiters between numbers and keep example input/output tokens intact.
      key = key.replace(/(?<!\d)[、,，;；:：。！？?!]|[、,，;；:：。！？?!](?!\d)/g, "")
        .replace(/\.(?=$|[ \t]*\p{Script=Han})/gu, "")
        .replace(/[「」『』【】]/g, "")
        .replace(/(?<=[A-Za-z0-9_.])\s+(?=[A-Za-z0-9_.])/g, "\u0001")
        .replace(/\s+/g, "").replaceAll("\u0001", " ");
    } else {
      key = key.replace(/\s+/g, " ");
    }
    if (key) rows.push({ index, key, prose, protectedTokens: [...key.matchAll(criticalTokens)].map(token => token[0]).join("\0") });
  }
  return { lines, rows };
}

function atMostEdits(first: string, second: string, budget: number): boolean {
  if (Math.abs(first.length - second.length) > budget) return false;
  let prefix = 0;
  while (prefix < first.length && prefix < second.length && first[prefix] === second[prefix]) prefix++;
  if (prefix === first.length || prefix === second.length) return true;
  if (!budget) return false;
  const left = first.slice(prefix);
  const right = second.slice(prefix);
  return atMostEdits(left.slice(1), right.slice(1), budget - 1) ||
    atMostEdits(left.slice(1), right, budget - 1) || atMostEdits(left, right.slice(1), budget - 1);
}

function extendsProse(longer: TranscriptRow, shorter: TranscriptRow) {
  if (!longer.prose || !shorter.prose || shorter.key.length < 16 || longer.key.length <= shorter.key.length ||
      !longer.key.startsWith(shorter.key)) return false;
  const asciiToken = /[a-z0-9_.]/i;
  return !asciiToken.test(shorter.key.at(-1) ?? "") || !asciiToken.test(longer.key[shorter.key.length]);
}

function rowsMatch(first: TranscriptRow[], second: TranscriptRow[]) {
  let similar = 0;
  let anchors = 0;
  for (const [index, left] of first.entries()) {
    const right = second[index];
    if (left.key === right.key) {
      if (left.prose && left.key.length >= 16) anchors++;
      continue;
    }
    if (extendsProse(left, right) || extendsProse(right, left)) {
      similar++;
      continue;
    }
    if (!left.prose || !right.prose || Math.min(left.key.length, right.key.length) < 25 ||
        left.protectedTokens !== right.protectedTokens || !atMostEdits(left.key, right.key, 2)) return false;
    similar++;
  }
  // Treat wording drift as OCR variation only when other prose in the same span agrees.
  return !similar || anchors >= Math.max(2, similar);
}

function containedAt(rows: TranscriptRow[], excerpt: TranscriptRow[]) {
  if (!excerpt.length) return -1;
  return rows.findIndex((_, start) => start + excerpt.length <= rows.length &&
    rowsMatch(rows.slice(start, start + excerpt.length), excerpt));
}

function expandedRows(accepted: ReturnType<typeof transcriptRows>, observed: ReturnType<typeof transcriptRows>,
  start: number, observedStart: number, count: number) {
  const oldRows = accepted.rows.slice(start, start + count);
  const newRows = observed.rows.slice(observedStart, observedStart + count);
  if (oldRows.length !== count || newRows.length !== count || !rowsMatch(oldRows, newRows)) return accepted.lines;
  let lines = accepted.lines;
  for (const [index, row] of oldRows.entries()) {
    const newer = newRows[index];
    if (!extendsProse(newer, row)) continue;
    if (lines === accepted.lines) lines = accepted.lines.slice();
    const oldText = accepted.lines[row.index];
    const newText = observed.lines[newer.index];
    const overlap = sentenceJoin({ text: oldText, sentences: transcriptSentences(oldText) }, newText, transcriptSentences(newText));
    lines[row.index] = overlap ? oldText + newText.slice(overlap.cut) : newText;
  }
  return lines;
}

function projectedRow(row: TranscriptRow) {
  return row.prose ? row.key : "\n" + row.key + "\n";
}

function transcriptOverlap(first: TranscriptRow[], second: TranscriptRow[]) {
  const projection = first.map(projectedRow).join("");
  let best = 0;
  let prefix = "";
  const keys = new Set<string>();
  for (const [index, row] of second.entries()) {
    keys.add(row.key);
    prefix += projectedRow(row);
    // A single short example value or repeated identical rows are ambiguous.
    if (keys.size < 2 && !(row.prose && row.key.length >= 16)) continue;
    if (projection.endsWith(prefix) ||
        (index < first.length && rowsMatch(first.slice(first.length - index - 1), second.slice(0, index + 1)))) {
      best = index + 1;
    }
  }
  return best;
}

type Transcript = ReturnType<typeof transcriptRows>;

type Paragraph = {
  start: number;
  end: number;
  key: string;
  kind: "text" | "example" | "data";
};

const exampleTitle = /^(?:原始样例|原始示例|输入输出样例|输入输出示例|(?:样例|示例|example|sample)(?=\s*(?:\d|[:：]|$)))/iu;
const statementSection = /^(?:题目描述|描述|题干|输入描述|输入格式|输出描述|输出格式|约束|数据范围|提示)(?=\s*[:：]|\s*$)/u;
const sampleExplanation = /^(?:样例说明|说明|解释|explanation)(?=\s*[:：]|\s*$)/iu;
const sampleLabel = /^(?:输入|输出|input|output)\s*[:：]/iu;
const listItem = /^(?:[•●▪◦‣·*]|[-–]\s|(?:操作|步骤)\s*\d+|[（(]?\d+[.)、）](?=\s|\p{L}))/u;

function transcriptParagraphs({ lines, rows }: Transcript) {
  const paragraphs: Paragraph[] = [];
  let paragraph: Paragraph | undefined;
  let previous: TranscriptRow | undefined;
  for (const row of rows) {
    const line = lines[row.index].trim();
    const example = exampleTitle.test(line);
    const section = statementSection.test(line);
    const kind = !section && (sampleLabel.test(line) || !row.prose) ? "data" : "text";
    const previousLine = previous ? lines[previous.index].trimEnd() : "";
    const separated = previous !== undefined && row.index > previous.index + 1;
    const continuesExample = paragraph?.kind === "example" && (!separated || kind === "data" || sampleExplanation.test(line));
    if (!paragraph || example || section ||
        (!continuesExample && (kind !== paragraph.kind ||
          (kind === "text" && (separated || listItem.test(line) ||
            statementSection.test(previousLine) || /[。！？.!?；;]$/u.test(previousLine)))))) {
      if (paragraph) paragraph.end = row.index;
      paragraph = { start: row.index, end: lines.length, kind: example ? "example" : kind, key: "" };
      paragraphs.push(paragraph);
    }
    paragraph.key += projectedRow(row);
    previous = row;
  }
  return paragraphs;
}

type Sentence = { start: number; contentEnd: number; end: number; key: string };
type SentenceTail = { paragraph: Paragraph; lastLine: number; text: string; sentences: Sentence[] };

const sentenceEnding = /(?:[。！？!?；;]+|[.．]+(?=[”’」』")）]*(?:\s|\p{Script=Han}|$)))[”’」』")）]*/gu;

function transcriptSentences(text: string) {
  const sentences: Sentence[] = [];
  let start = 0;
  function record(contentEnd: number, end: number) {
    const key = transcriptRows(text.slice(start, contentEnd)).rows.map(row => row.key).join("");
    if (key) sentences.push({ start, contentEnd, end, key });
    start = end;
  }
  for (const match of text.matchAll(sentenceEnding)) record(match.index, match.index + match[0].length);
  if (start < text.length) record(text.length, text.length);
  return sentences;
}

function sentenceJoin(known: Pick<SentenceTail, "text" | "sentences">, incoming: string, next: Sentence[], minimum = 6) {
  const previous = known.sentences;
  for (let count = Math.min(previous.length, next.length); count > 0; count--) {
    const old = previous.slice(-count);
    const last = count - 1;
    let cut = next[last].end;
    let matches = true;
    for (const [index, past] of old.entries()) {
      const observed = next[index];
      const pastComplete = past.contentEnd < past.end;
      if (past.key === observed.key) {
        if (!pastComplete) cut = observed.contentEnd;
        continue;
      }

      if (index === last && !pastComplete && past.key.length >= minimum) {
        const prefix = known.text.slice(past.start, past.contentEnd).trim();
        const raw = incoming.slice(observed.start, observed.contentEnd);
        const lead = raw.length - raw.trimStart().length;
        const following = raw[lead + prefix.length] ?? "";
        // A frame may end partway through a sentence. Do not split a number or word.
        if (raw.trimStart().startsWith(prefix) &&
            !(/[A-Za-z0-9_.]$/.test(prefix) && /^[A-Za-z0-9_.]/.test(following))) {
          cut = observed.start + lead + prefix.length;
          continue;
        }
      }
      const beforeSuffix = past.key[past.key.length - observed.key.length - 1] ?? "";
      if (index === 0 && pastComplete && observed.contentEnd < observed.end &&
          observed.key.length >= Math.max(minimum, 8) && past.key.endsWith(observed.key) &&
          !(/[A-Za-z0-9_.]/.test(beforeSuffix) && /^[A-Za-z0-9_.]/.test(observed.key))) continue;
      matches = false;
      break;
    }
    const length = next.slice(0, count).reduce((total, sentence, index) =>
      total + Math.min(sentence.key.length, old[index].key.length), 0);
    if (matches && length >= minimum) return { cut, length };
  }
  return undefined;
}

function sentenceTails({ lines }: Transcript, paragraphs: Paragraph[]) {
  const tails: SentenceTail[] = [];
  let start = 0;
  let previousEnd = -2;
  for (const paragraph of paragraphs) {
    if (paragraph.kind !== "text") {
      previousEnd = -2;
      continue;
    }
    const firstLine = lines[paragraph.start].trim();
    if (paragraph.start !== previousEnd + 1 || statementSection.test(firstLine) || listItem.test(firstLine)) start = paragraph.start;
    let lastLine = paragraph.end - 1;
    while (lastLine > paragraph.start && !lines[lastLine].trim()) lastLine--;
    const text = lines.slice(start, lastLine + 1).join("\n");
    tails.push({ paragraph, lastLine, text, sentences: transcriptSentences(text) });
    previousEnd = lastLine;
  }
  return tails;
}

function sharesSentenceTail(first: string, second: string) {
  const before = transcriptRows(first);
  const after = transcriptRows(second);
  const previousParagraphs = transcriptParagraphs(before);
  const nextParagraph = transcriptParagraphs(after)[0];
  if (previousParagraphs.at(-1)?.kind !== "text" || nextParagraph?.kind !== "text") return false;
  const tail = sentenceTails(before, previousParagraphs).at(-1);
  const text = after.lines.slice(nextParagraph.start, nextParagraph.end).join("\n");
  return !!tail && !!sentenceJoin(tail, text, transcriptSentences(text), 8);
}

function mergeNovelParagraphs(original: string[], incoming: string[], preferEarlier = false) {
  const accepted = transcriptRows(original.join("\n"), true);
  const observed = transcriptRows(incoming.join("\n"), true);
  const existingParagraphs = transcriptParagraphs(accepted);
  const positions = new Map<string, number>();
  let tails: SentenceTail[] | undefined;
  const continuations = new Map<number, string>();
  for (const paragraph of existingParagraphs) {
    if (paragraph.kind !== "data" && !positions.has(paragraph.key)) positions.set(paragraph.key, paragraph.start);
  }

  const additions = new Map<number, Paragraph[]>();
  const seen = new Set<string>();
  let pending: Paragraph[] = [];
  let previousAnchor = -1;
  let dropped = false;
  function insertAt(index: number) {
    if (!pending.length) return;
    additions.set(index, [...(additions.get(index) ?? []), ...pending]);
    pending = [];
  }

  for (const paragraph of transcriptParagraphs(observed)) {
    // Treat each labeled example as a unit. Unlabeled data rows can legitimately repeat.
    const key = paragraph.kind === "data" ? undefined : paragraph.key;
    const anchor = key === undefined ? undefined : positions.get(key);
    if (anchor !== undefined) {
      if (anchor >= previousAnchor) insertAt(anchor);
      previousAnchor = Math.max(previousAnchor, anchor);
      dropped = true;
      continue;
    }

    if (paragraph.kind === "text") {
      let end = paragraph.end;
      while (end > paragraph.start && !incoming[end - 1].trim()) end--;
      const text = incoming.slice(paragraph.start, end).join("\n");
      const sentences = transcriptSentences(text);
      let match: { tail: SentenceTail; cut: number; length: number } | undefined;
      for (const tail of (tails ??= sentenceTails(accepted, existingParagraphs))) {
        const join = sentenceJoin(tail, text, sentences);
        if (join && (!match || join.length >= match.length)) match = { tail, ...join };
      }
      if (match) {
        const { tail, cut } = match;
        if (tail.paragraph.start >= previousAnchor) insertAt(tail.paragraph.start);
        previousAnchor = Math.max(previousAnchor, tail.paragraph.start);
        const added = text.slice(cut);
        if (added.trim()) {
          continuations.set(tail.lastLine, (continuations.get(tail.lastLine) ?? "") + added);
          tail.text += added;
          tail.sentences = transcriptSentences(tail.text);
        }
        dropped = true;
        continue;
      }
    }

    if (key === undefined || !seen.has(key)) {
      pending.push(paragraph);
      if (key !== undefined) seen.add(key);
    } else {
      dropped = true;
    }
  }
  const following = preferEarlier ? existingParagraphs.find(paragraph => paragraph.start > previousAnchor) : undefined;
  insertAt(following?.start ?? original.length);

  if (!original.length && !dropped) return incoming;
  if (!additions.size && !continuations.size) return original;

  const merged: string[] = [];
  for (let index = 0; index <= original.length; index++) {
    const inserted = additions.get(index) ?? [];
    for (const [position, paragraph] of inserted.entries()) {
      if (merged.length && merged.at(-1)?.trim() &&
          (paragraph.start > 0 ? !incoming[paragraph.start - 1].trim() : !incoming[0]?.trim())) merged.push("");
      let end = paragraph.end;
      if (index === original.length && position === inserted.length - 1 && paragraph.kind === "text") {
        while (end > paragraph.start && !incoming[end - 1].trim()) end--;
      }
      merged.push(...incoming.slice(paragraph.start, end));
    }
    if (index < original.length) merged.push(original[index] + (continuations.get(index) ?? ""));
  }
  return merged;
}

export function mergeStatementTranscript(current: string, frame: string, prependIfSeparate = false) {
  if (!frame.trim()) return current;
  const sameSections = reconcileNamedStatementBlocks(current, frame, mergeUnnumberedTranscript);
  const merged = sameSections ?? cleanNamedStatementBlocks(mergeUnnumberedTranscript(current, frame, prependIfSeparate));
  // Removing a repeated trailing block can leave only its separator. A rescan with the
  // same source content must not mark this as new evidence or restart the timer.
  return merged.replace(/[\r\n\u0085\u2028\u2029]+$/u, "") === current.replace(/[\r\n\u0085\u2028\u2029]+$/u, "") ? current : merged;
}

function mergeUnnumberedTranscript(current: string, frame: string, prependIfSeparate = false) {
  if (!frame.trim()) return current;
  if (!current.trim()) return mergeNovelParagraphs([], transcriptRows(frame, true).lines).join("\n");

  const accepted = transcriptRows(current);
  const observed = transcriptRows(frame);
  const before = accepted.rows;
  const after = observed.rows;
  const render = (lines: string[]) => lines === accepted.lines ? current : lines.join("\n");
  if (!after.length) return current;
  if (!before.length) return frame;

  const covered = containedAt(before, after);
  if (covered >= 0) {
    const lines = expandedRows(accepted, observed, covered, 0, after.length);
    return render(lines);
  }
  // Compact prose keys permit comparison when OCR rewraps the same paragraphs.
  const projection = before.map(projectedRow).join("");
  const excerpt = after.map(projectedRow).join("");
  const offset = projection.indexOf(excerpt);
  if (offset >= 0 && !/^\d\d/.test((projection[offset - 1] ?? "") + excerpt[0]) &&
      !/^\d\d/.test(excerpt.at(-1) + (projection[offset + excerpt.length] ?? ""))) return current;

  const inside = containedAt(after, before);
  if (inside >= 0) {
    const start = after[inside].index;
    const end = after[inside + before.length - 1].index;
    const lines = expandedRows(accepted, observed, 0, inside, before.length);
    const withPrefix = mergeNovelParagraphs(lines, observed.lines.slice(0, start), true);
    return render(mergeNovelParagraphs(withPrefix, observed.lines.slice(end + 1)));
  }

  const appendOverlap = transcriptOverlap(before, after);
  const prependOverlap = transcriptOverlap(after, before);
  if (appendOverlap && appendOverlap >= prependOverlap) {
    const lines = expandedRows(accepted, observed, before.length - appendOverlap, 0, appendOverlap);
    return render(mergeNovelParagraphs(lines, observed.lines.slice(after[appendOverlap - 1].index + 1)));
  }
  if (prependOverlap) {
    const lines = expandedRows(accepted, observed, 0, after.length - prependOverlap, prependOverlap);
    return render(mergeNovelParagraphs(lines, observed.lines.slice(0, after[after.length - prependOverlap].index), true));
  }
  const lines = mergeNovelParagraphs(accepted.lines, observed.lines, prependIfSeparate);
  return render(lines);
}

export function finalizeStatementTranscript(statement: string) {
  statement = cleanNamedStatementBlocks(statement);
  const headings = new Set<string>();
  const passages = new Set<string>();
  const sentences = new Set<string>();
  const examples = new Set<string>();
  let section = "题目描述";
  let operation = "";
  // Work with offsets into the original text so that normalization affects comparison only.
  const lineStarts = [0];
  for (const lineBreak of statement.matchAll(/\r\n?|\n/g)) lineStarts.push(lineBreak.index + lineBreak[0].length);
  const paragraphs = transcriptParagraphs(transcriptRows(statement, true));
  const originalLineStart = (line: number) => lineStarts[line] ?? statement.length;
  const retained = [statement.slice(0, paragraphs.length ? originalLineStart(paragraphs[0].start) : statement.length)];

  for (const paragraph of paragraphs) {
    const raw = statement.slice(originalLineStart(paragraph.start), originalLineStart(paragraph.end));
    if (paragraph.kind !== "text") {
      // An entire numbered sample may be duplicated by scanning, but every row inside a sample matters.
      if (paragraph.kind === "example" && /^(?:样例|示例|example|sample)\s*[0-9０-９]+/iu.test(raw.trimStart())) {
        if (examples.has(paragraph.key)) continue;
        examples.add(paragraph.key);
      }
      retained.push(raw);
      continue;
    }

    const trimmed = raw.trimStart();
    const label = statementSection.exec(trimmed)?.[0];
    let heading = "";
    let body = raw;
    if (label) {
      const labelEnd = raw.length - trimmed.length + label.length;
      const delimiter = /^[ \t]*(?:[:：][ \t]*)?/u.exec(raw.slice(labelEnd))?.[0] ?? "";
      const headingEnd = labelEnd + delimiter.length;
      const key = label === "描述" || label === "题干" ? "题目描述"
        : label === "输入格式" ? "输入描述" : label === "输出格式" ? "输出描述" : label;
      section = key;
      operation = "";
      if (!headings.has(key)) {
        heading = raw.slice(0, headingEnd);
        headings.add(key);
      }
      body = raw.slice(headingEnd);
    }

    if (!body.trim()) {
      if (heading || !label) retained.push(heading + body);
      continue;
    }

    const item = /^(?:[•●▪◦‣·*][ \t]*|[-–][ \t]+)?((?:操作|步骤)[ \t]*[0-9０-９]+)(?=[ \t:：、.)）]|$)/u.exec(body.trimStart())?.[1];
    if (item) operation = item.normalize("NFKC").replace(/\s+/g, "");
    const scope = operation ? "操作\0" + operation + "\0" : "小节\0" + section + "\0";
    const passage = transcriptRows(body).rows.map(projectedRow).join("");
    if (passage && passages.has(scope + passage)) {
      if (heading) retained.push(heading + (/\s*$/u.exec(raw)?.[0] ?? ""));
      continue;
    }
    if (passage) passages.add(scope + passage);

    const parts = transcriptSentences(body);
    const novel = parts.filter(({ key }) => {
      if (sentences.has(scope + key)) return false;
      sentences.add(scope + key);
      return true;
    });
    if (parts.length === novel.length) {
      retained.push(heading + body);
    } else if (novel.length) {
      const trailing = body.slice(parts[parts.length - 1].end);
      retained.push(heading + novel.map(({ start, end }) => body.slice(start, end)).join("") + trailing);
    } else if (heading) {
      retained.push(heading + (/\s*$/u.exec(raw)?.[0] ?? ""));
    }
  }
  return retained.join("");
}

export function hasFragment(fragments: Fragment[], candidate: Fragment) {
  const accepted = fragments.flatMap(statementParts).map(passageKey);
  const passages = statementParts(candidate).map(passageKey);
  return passages.length > 0 && passages.every(part => accepted.some(source => containsPassage(source, part)));
}

function overlapLines(fragment: Fragment) {
  return new Set([fragment.statement, ...statementSections.map(section => fragment.sections[section])]
    .flatMap(source => transcriptRows(source).rows)
    .filter(({ key, prose }) => prose && key.length >= 10)
    .map(({ key }) => key));
}

function hasEdgeOverlap(first: string, second: string) {
  const prefix = textKey(second).slice(0, 240);
  const suffix = textKey(first).slice(-240);
  for (let length = Math.min(prefix.length, suffix.length); length >= 28; length--) {
    if (suffix.endsWith(prefix.slice(0, length))) return true;
  }
  return false;
}

export function continuesQuestion(fragments: Fragment[], candidate: Fragment) {
  const nextLines = overlapLines(candidate);
  const templateName = candidate.sections.template.match(/\bdef\s+([A-Za-z_]\w{4,})\s*\(/)?.[1];
  return fragments.some(fragment => {
    const shared = [...overlapLines(fragment)].filter(line => nextLines.has(line));
    if (shared.reduce((characters, line) => characters + line.length, 0) >= 24) return true;
    if (hasEdgeOverlap(fragment.statement, candidate.statement) || hasEdgeOverlap(candidate.statement, fragment.statement) ||
        sharesSentenceTail(fragment.statement, candidate.statement) || sharesSentenceTail(candidate.statement, fragment.statement)) return true;
    return !!templateName && new RegExp(`\\b${templateName}\\s*\\(`).test(fragment.statement);
  });
}
