type Kind = "prose" | "sample" | "data" | "heading" | "operation";
type Span = { start: number; end: number; kind: Kind };
type Unit = Span & { key: string };

const sampleHeading = /^(?:输入输出(?:示例|样例)|(?:示例|样例|example|sample)(?![\p{L}]))\s*[\d０-９]*(?:\s*[:：]|\s*$)/iu;
const sectionHeading = /^(?:题目描述|描述|题干|输入描述|输入格式|输出描述|输出格式|约束|数据范围|提示|description|constraints|input format|output format)(?:\s*[:：]|\s*$)/iu;
const sampleLabel = /^(?:输入|输出|input|output)[ \t\u3000]*[:：]/iu;
const operationHeading = /^(?:[•●▪◦‣]\s*)?(?:(?:操作|步骤|operation|step)\s*[\d０-９]+\s*[:：、.)）]|[\d０-９]+\s*[.)、）]\s*(?=\p{L})|[①-⑳])/iu;
const dataLine = /^(?:[^\p{L}]+|(?:YES|NO)(?:[ \t]+(?:YES|NO))*)$/iu;
const toHalfwidth = (char: string) => String.fromCharCode(char.charCodeAt(0) - 0xfee0);
const superscriptDigits = "⁰¹²³⁴⁵⁶⁷⁸⁹";

export function proseKey(raw: string) {
  return raw.normalize("NFC")
    .replace(/[\uff01-\uff5e]/g, toHalfwidth)
    .replace(/^\s*[•●▪◦‣][ \t]*/gm, "")
    .replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹]+/g, digits => "^" + [...digits].map(digit => superscriptDigits.indexOf(digit)).join(""))
    .replace(/\^\{([+-]?\d+)\}/g, "^$1")
    .replace(/≤|\\leq?\b/g, "<=").replace(/≥|\\geq?\b/g, ">=")
    .replace(/−/g, "-").replace(/。/g, ".")
    .replace(/\s+/g, " ").trim()
    .replace(/(?<=\p{Script=Han}) (?=[\p{Script=Han}A-Za-z0-9])/gu, "")
    .replace(/(?<=[A-Za-z0-9]) (?=\p{Script=Han})/gu, "")
    .replace(/ *([,:;!?()[\]{}<>]=?) */g, "$1");
}

function dataKey(raw: string) {
  const rows: string[] = [];
  // Remove only boundary line breaks. Interior empty rows and all data spaces can be significant.
  for (const sourceLine of raw.replace(/(?:\r\n|\r|\n)+$/u, "").split(/\r\n|\r|\n/)) {
    const text = sourceLine.trimStart();
    const label = (sampleHeading.exec(text) ?? sampleLabel.exec(text))?.[0];
    if (!label) {
      rows.push(sourceLine);
      continue;
    }
    rows.push(proseKey(label));
    // One conventional separator after a label does not belong to inline data.
    const inlineData = text.slice(label.length).replace(/^[ \t\u3000]/u, "");
    if (inlineData) rows.push(inlineData);
  }
  return rows.join("\n");
}

function spans(text: string) {
  const lines = [...text.matchAll(/[^\r\n]*(?:\r\n|\r|\n|$)/g)]
    .filter(match => match[0])
    .map(match => ({
      start: match.index,
      end: match.index + match[0].length,
      text: match[0].trim(),
    }));

  function classify(line: string): Kind {
    if (sampleHeading.test(line)) return "sample";
    if (sectionHeading.test(line)) return "heading";
    if (operationHeading.test(line)) return "operation";
    if (sampleLabel.test(line) || dataLine.test(line)) return "data";
    return "prose";
  }

  const units: Span[] = [];
  for (let index = 0; index < lines.length;) {
    const first = lines[index++];
    if (!first.text) continue;
    const kind = classify(first.text);
    const heading = kind === "heading" ? sectionHeading.exec(first.text)?.[0] : undefined;
    if (heading) {
      const offset = text.indexOf(first.text, first.start);
      const end = offset + heading.length;
      units.push({ start: first.start, end, kind });
      if (first.text.slice(heading.length).trim()) units.push({ start: end, end: first.end, kind: "prose" });
      continue;
    }

    let end = first.end;
    while (index < lines.length) {
      const next = lines[index];
      const nextKind = classify(next.text);
      // Keep numbered samples intact, including their explanations, until a new labeled block.
      const absorb = kind === "sample" ? !next.text || nextKind === "data" || nextKind === "prose"
        : kind === "data" ? !next.text || nextKind === "data"
          : !!next.text && nextKind === "prose";
      if (!absorb) break;
      end = next.end;
      index++;
    }

    if (kind !== "prose") {
      units.push({ start: first.start, end, kind });
      continue;
    }
    let start = first.start;
    const raw = text.slice(start, end);
    // Prose has movable line endings, unlike sample data. Keep source offsets and punctuation.
    for (const delimiter of raw.matchAll(/(?:[。！？!?；;]+|[.．]+(?=\s|$))[”’」』")）]*/gu)) {
      const pieceEnd = first.start + delimiter.index + delimiter[0].length;
      units.push({ start, end: pieceEnd, kind });
      start = pieceEnd;
    }
    if (text.slice(start, end).trim()) units.push({ start, end, kind });
  }
  return units;
}

function units(text: string): Unit[] {
  return spans(text).map(span => {
    const raw = text.slice(span.start, span.end);
    const key = span.kind === "sample" || span.kind === "data" ? dataKey(raw) : proseKey(raw);
    return { ...span, key };
  });
}

function projection(read: Unit[]) {
  const keys: string[][] = [];
  let prose: string[] = [];
  function flush() {
    if (prose.length) keys.push(["prose", proseKey(prose.join(" "))]);
    prose = [];
  }
  for (const unit of read) {
    if (unit.kind === "sample" || unit.kind === "data") {
      flush();
      keys.push([unit.kind, unit.key]);
    } else {
      prose.push(unit.key);
    }
  }
  flush();
  return JSON.stringify(keys);
}

/** Confirm only text that both OCR reads place in the same order. */
export function verifyStatementReads(primary: string, check: string): { statement: string; complete: boolean } {
  if (!primary.trim() || !check.trim()) return { statement: "", complete: false };
  const first = units(primary);
  const second = units(check);
  if (projection(first) === projection(second)) return { statement: primary, complete: true };

  // A camera page should have far fewer logical blocks. Do not allocate an unbounded worker matrix.
  if (first.length * second.length > 250_000) return { statement: "", complete: false };

  const width = second.length + 1;
  const score = new Uint16Array((first.length + 1) * width);
  const matches = (a: Unit, b: Unit) => a.kind === b.kind && a.key === b.key && !!a.key;
  for (let i = first.length - 1; i >= 0; i--) {
    for (let j = second.length - 1; j >= 0; j--) {
      const offset = i * width + j;
      score[offset] = matches(first[i], second[j]) ? 1 + score[offset + width + 1]
        : Math.max(score[offset + width], score[offset + 1]);
    }
  }

  const retained: Unit[] = [];
  for (let i = 0, j = 0; i < first.length && j < second.length;) {
    if (matches(first[i], second[j])) {
      retained.push(first[i]);
      i++;
      j++;
    } else if (score[(i + 1) * width + j] >= score[i * width + j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  if (!retained.some(unit => unit.kind !== "heading")) return { statement: "", complete: false };

  let statement = "";
  let previous: Unit | undefined;
  for (const unit of retained) {
    const gap = previous ? primary.slice(previous.end, unit.start) : "";
    if (gap.trim()) {
      statement += statement.endsWith("\n") || statement.endsWith("\r") ? "" : "\n";
    } else {
      statement += gap;
    }
    statement += primary.slice(unit.start, unit.end);
    previous = unit;
  }
  return { statement, complete: false };
}
