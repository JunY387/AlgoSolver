import { editorLabels } from "./editor-template";
import type { AnswerEditor } from "./editor-template";
import type { EditorRow } from "./editor-collection";
import { downloadBlob } from "./download-blob";

export type SessionPdfProblem = {
  number: string;
  title: string;
  statement: string;
  summary: string;
  approach: string;
  complexity: string;
  code: string;
  readingCode?: boolean;
  unnumbered?: boolean;
  stitched?: boolean;
  inferredLines?: number[];
  assumptions?: string;
  frameCount?: number;
  firstLine?: number;
  sourceRows?: readonly EditorRow[];
  editor?: AnswerEditor;
  kind?: "algorithm" | "single_choice" | "multiple_choice";
  options?: readonly { label: string; text: string }[];
  selectedOptions?: readonly string[];
  phase?: "collecting" | "solving" | "solved" | "failed";
  statementPhoto?: string;
};

const pageWidth = 595.28;
const pageHeight = 841.89;
const pixelScale = 2;
const margin = 45;
const contentWidth = pageWidth - margin * 2;
const contentTop = 104;
const contentBottom = 779;
const bodyFont = '"PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif';
const codeFont = '"Cascadia Mono", Menlo, Consolas, "Microsoft YaHei", monospace';
const ink = "#192a24";
const secondary = "#53685d";
const accent = "#237659";
const rule = "#d8e4dc";

type SectionLayout = {
  label: string;
  lines: string[];
  font: string;
  lineHeight: number;
  baselineOffset: number;
  inset: number;
  background: string;
  foreground: string;
};

type ReadCodeRecord = Pick<SessionPdfProblem, "title" | "summary" | "approach" | "complexity" | "code" |
  "firstLine" | "sourceRows" | "unnumbered" | "stitched" | "inferredLines" | "assumptions" | "frameCount">;

function readingNotes(record: ReadCodeRecord) {
  const notes: [string, string][] = [];
  const count = record.frameCount ? `共收录 ${record.frameCount} 屏。` : "";
  if (record.stitched) {
    const inferred = [...new Set(record.inferredLines)].sort((a, b) => a - b);
    notes.push(
      ["拼接说明", count + "AI 拼接稿可能包含推断内容。解析中的「第 N 行」按拼接稿从 1 编号。"],
      ["推断行号", inferred.length ? "第 " + inferred.join("、") + " 行" : "模型未标出具体行号。"],
      ["推断依据", record.assumptions?.trim() || "模型未提供推断依据。"],
    );
  } else {
    const note = count + (record.unnumbered ? "代码按收录顺序从 1 编号，解析中的「第 N 行」指收录序号。" : "");
    if (note) notes.push(["收录说明", note]);
  }
  return notes;
}

function codeRows(record: ReadCodeRecord): readonly EditorRow[] {
  if (!record.code) return record.sourceRows ?? [];
  const start = record.stitched ? 1 : record.firstLine ?? 1;
  return record.code.split(/\r\n?|\n/).map((text, index) => ({ line: start + index, text }));
}

function fencedCode(text: string) {
  // A string or comment in the captured source may itself contain Markdown fences.
  const longest = (text.match(/`+/g) ?? []).reduce((max, run) => Math.max(max, run.length), 2);
  const fence = "`".repeat(longest + 1);
  return `${fence}\n${text}\n${fence}`;
}

export function buildReadCodeMarkdown(record: ReadCodeRecord) {
  const parts = ["# " + (record.title.trim() || "代码解析")];
  for (const [label, text] of readingNotes(record)) parts.push("## " + label, text);
  if (record.summary) parts.push("## 代码概述", record.summary);
  if (record.approach) parts.push("## 代码解析", record.approach);
  if (record.complexity) parts.push("## 复杂度", record.complexity);
  const rows = codeRows(record);
  if (rows.length) {
    const width = String(rows[rows.length - 1].line).length;
    const numbered = rows.map(row => String(row.line).padStart(width) + "  " + row.text).join("\n");
    if (record.code) {
      const sourceHeading = record.stitched ? "## AI 拼接稿"
        : record.unnumbered ? "## 原代码" : "## 原代码（从第 " + rows[0].line + " 行开始）";
      const gutter = record.stitched ? "拼接稿行号" : record.unnumbered ? "收录序号" : "原始行号";
      parts.push(sourceHeading, fencedCode(record.code),
        "<details><summary>查看" + gutter + "</summary>", fencedCode(numbered), "</details>");
    } else {
      parts.push(record.unnumbered ? "## 代码（收录序号）" : "## 已收录的代码行", fencedCode(numbered));
    }
  }
  return parts.join("\n\n") + "\n";
}

export function downloadReadCodeMarkdown(record: ReadCodeRecord) {
  const name = record.title.replace(/[\\/:*?"<>|]/g, "-").slice(0, 75).trim() || "代码解析";
  downloadBlob(new Blob([buildReadCodeMarkdown(record)], { type: "text/markdown;charset=utf-8" }), name + ".md");
}

export async function downloadHistoryPdf(records: readonly SessionPdfProblem[]) {
  const pdf = await buildSessionPdf(records);
  const name = records.length === 1 ? records[0].title.replace(/[\\/:*?"<>|]/g, "-").slice(0, 75).trim() : "";
  const date = new Intl.DateTimeFormat("sv-SE").format(new Date());
  const fallback = records.some(record => record.readingCode)
    ? `扫描记录-${date}-共${records.length}条` : `扫描题目-${date}-共${records.length}题`;
  downloadBlob(pdf, (name || fallback) + ".pdf");
}

export async function buildSessionPdf(records: readonly SessionPdfProblem[], startedAt?: Date): Promise<Blob> {
  if (records.length === 0) throw new Error("暂无可导出的记录。");

  const canvas = document.createElement("canvas");
  canvas.width = Math.ceil(pageWidth * pixelScale);
  canvas.height = Math.ceil(pageHeight * pixelScale);
  const context = canvas.getContext("2d", { alpha: false });
  if (!context) throw new Error("当前浏览器无法生成 PDF。");
  const ctx = context;
  ctx.scale(pixelScale, pixelScale);
  ctx.textBaseline = "alphabetic";

  const pages: Blob[] = [];
  const timestamp = startedAt && Number.isFinite(startedAt.getTime())
    ? new Intl.DateTimeFormat("zh-CN", { dateStyle: "medium", timeStyle: "short" }).format(startedAt)
    : "";
  const containsCode = records.some(record => record.readingCode);
  const count = `共 ${records.length} ${containsCode ? "条记录" : "道"}`;
  const details = timestamp ? `${timestamp} 开始扫描    ${count}` : count;
  const reportTitle = containsCode ? records.every(record => record.readingCode) ? "代码阅读记录" : "扫描记录"
    : records.some(record => choiceType(record.kind)) ? "题目扫描记录" : "算法题扫描记录";
  let y = contentTop;

  function paintPage() {
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, canvas.width / pixelScale, canvas.height / pixelScale);
    ctx.textAlign = "left";
    ctx.font = `700 20px ${bodyFont}`;
    ctx.fillStyle = ink;
    ctx.fillText(reportTitle, margin, 52);
    ctx.font = `10.5px ${bodyFont}`;
    ctx.fillStyle = secondary;
    ctx.fillText(details, margin, 74);
    ctx.fillStyle = rule;
    ctx.fillRect(margin, 87, contentWidth, 1);
    ctx.fillRect(margin, 795, contentWidth, 1);
    ctx.font = `10px ${bodyFont}`;
    ctx.fillStyle = secondary;
    ctx.textAlign = "right";
    ctx.fillText(`第 ${pages.length + 1} 页`, pageWidth - margin, 814);
    ctx.textAlign = "left";
    y = contentTop;
  }

  async function savePage() {
    const jpeg = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, "image/jpeg", 0.91));
    if (!jpeg || jpeg.type !== "image/jpeg" || !jpeg.size) throw new Error("无法编码 PDF 页面，请在手机浏览器中重试。");
    pages.push(jpeg);
  }

  async function nextPage() {
    await savePage();
    paintPage();
  }

  function sectionHeading(label: string) {
    ctx.fillStyle = accent;
    ctx.font = `700 12px ${bodyFont}`;
    ctx.fillText(label, margin, y + 12);
    y += 21;
  }

  function prepareSection(label: string, value: string | readonly EditorRow[], style: "body" | "code" | "choice-answer" = "body"): SectionLayout | null {
    if (typeof value === "string" ? !value.trim() : !value.length) return null;

    const code = style === "code";
    const emphasized = style === "choice-answer";
    const fontSize = code ? 10.5 : emphasized ? 15 : 11.5;
    const lineHeight = code ? 15.5 : emphasized ? 26 : 18;
    const inset = style === "body" ? 0 : 11;
    const font = `${emphasized ? "700 " : ""}${fontSize}px ${code ? codeFont : bodyFont}`;
    const background = code ? "#eef4ef" : emphasized ? "#e4f3ea" : "";
    ctx.font = font;
    const width = contentWidth - inset * 2;
    const lines = typeof value === "string" ? wrapText(ctx, value, width, code) : wrapCodeRows(ctx, value, width);
    const foreground = emphasized ? "#125140" : ink;
    const baselineOffset = fontSize + (emphasized ? 3.5 : 1.5);
    return { label, lines, font, lineHeight, baselineOffset, inset, background, foreground };
  }

  async function drawPhoto(source: string, label: string) {
    const image = new Image();
    image.src = source;
    try {
      await image.decode();
    } catch {
      await drawSection(prepareSection(label, "原图无法读取。")!);
      return;
    }
    const scale = Math.min(contentWidth / image.naturalWidth, (contentBottom - contentTop - 21) / image.naturalHeight);
    const width = image.naturalWidth * scale;
    const height = image.naturalHeight * scale;
    if (y + 21 + height > contentBottom) await nextPage();
    sectionHeading(label);
    ctx.drawImage(image, margin, y, width, height);
    y += height + 14;
  }

  async function drawSection(section: SectionLayout) {
    const { label, lines, font, lineHeight, baselineOffset, inset, background, foreground } = section;
    if (y + 21 + lineHeight * Math.min(2, lines.length) > contentBottom) await nextPage();
    sectionHeading(label);

    for (const line of lines) {
      if (y + lineHeight > contentBottom) {
        await nextPage();
        sectionHeading(`${label}（续）`);
      }
      if (background) {
        ctx.fillStyle = background;
        ctx.fillRect(margin, y, contentWidth, lineHeight + 0.15);
      }
      ctx.font = font;
      ctx.fillStyle = foreground;
      ctx.fillText(line, margin + inset, y + baselineOffset);
      y += lineHeight;
    }
    y += 14;
  }

  paintPage();
  try {
    for (const record of records) {
      const number = record.number.trim().replace(/^(?:第|[#＃])\s*|\s*题$/g, "");
      const title = record.readingCode ? record.title.trim() || "代码解析" : titleWithoutNumber(record.title, number);
      const choice = choiceType(record.kind);
      const hasAnswer = !record.phase || record.phase === "solved";
      const headingFont = `700 18px ${bodyFont}`;
      ctx.font = headingFont;
      const titleLines = wrapText(ctx, title, contentWidth, false);
      const opening = record.readingCode ? readingNotes(record).map(([label, text]) => prepareSection(label, text))
        : [prepareSection("识别原题", record.statement)];
      if (choice) {
        const options = record.options?.map(option => `${option.label.trim()}    ${option.text.trim()}`) ?? [];
        opening.push(prepareSection("选项", options.join("\n")));
      }
      opening.push(prepareSection(record.readingCode ? "代码概述" : "题目总结", record.summary));

      let sections: (SectionLayout | null)[];
      let keepHeight = 18 + Math.min(titleLines.length, 2) * 25 + 53;
      if (record.readingCode) {
        const heading = record.stitched ? "AI 拼接稿"
          : (hasAnswer ? "原代码" : "已收录的代码行") + (record.unnumbered ? "（收录序号）" : "");
        sections = [
          ...opening,
          prepareSection("代码解析", record.approach),
          prepareSection("复杂度", record.complexity),
          prepareSection(heading, codeRows(record), "code"),
        ];
      } else if (choice) {
        const selection = record.selectedOptions?.map(label => label.trim()).filter(Boolean) ?? [];
        const correct = prepareSection("答案", selection.join("、") || "暂无答案", "choice-answer");
        const core = [...opening, correct];
        const coreHeight = core.reduce((height, section) =>
          height + (section ? 35 + section.lines.length * section.lineHeight : 0), 18 + titleLines.length * 25 + 10);
        if (coreHeight <= contentBottom - contentTop) keepHeight = coreHeight;
        sections = [...core, prepareSection("选项解析", record.approach)];
      } else {
        sections = [
          ...opening,
          prepareSection("解题思路", record.approach),
          prepareSection("复杂度", record.complexity),
          record.code && hasAnswer ? prepareSection("编辑器修改位置", editorLabels(record.editor, record.code).join("\n")) : null,
          record.code ? prepareSection("Python 3 答案", record.code, "code") : prepareSection("答案", "暂无答案"),
        ];
      }

      if (y + (y > contentTop ? 17 : 0) + keepHeight > contentBottom) await nextPage();
      if (y > contentTop) {
        ctx.fillStyle = rule;
        ctx.fillRect(margin, y, contentWidth, 1);
        y += 17;
      }
      ctx.font = `700 10.5px ${bodyFont}`;
      ctx.fillStyle = accent;
      const label = record.readingCode ? "看题 · 代码阅读" : `题号 ${number || "未识别"}${choice ? `    ${choice}` : ""}`;
      ctx.fillText(label, margin, y + 11);
      y += 18;
      for (const line of titleLines) {
        if (y + 25 > contentBottom) await nextPage();
        ctx.font = headingFont;
        ctx.fillStyle = ink;
        ctx.fillText(line, margin, y + 18);
        y += 25;
      }
      y += 10;

      for (const section of sections) if (section) await drawSection(section);
      if (!(record.readingCode && (record.stitched || record.frameCount)) && record.statementPhoto?.startsWith("data:image/jpeg;base64,")) {
        await drawPhoto(record.statementPhoto, record.readingCode ? "代码原图" : "题面原图");
      }
    }
    await savePage();
    return packPdf(pages, canvas.width, canvas.height);
  } finally {
    canvas.width = 0;
    canvas.height = 0;
  }
}

function choiceType(kind: SessionPdfProblem["kind"]) {
  if (kind === "single_choice") return "单选题";
  if (kind === "multiple_choice") return "多选题";
  return "";
}

function titleWithoutNumber(title: string, number: string) {
  if (!number) return title.trim() || "算法题";
  const literalNumber = number.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const prefix = new RegExp(`^\\s*(?:第\\s*|[#＃]\\s*)?${literalNumber}(?:\\s*题[\\s.．:：、)）-]*|[\\s.．:：、)）-]+)`, "i");
  return title.trim().replace(prefix, "").trim() || "算法题";
}

function wrapCodeRows(ctx: CanvasRenderingContext2D, rows: readonly EditorRow[], width: number) {
  const digits = String(rows[rows.length - 1].line).length;
  const indent = " ".repeat(digits + 2);
  const textWidth = width - ctx.measureText(indent).width;
  // Soft wraps must not look like newly photographed source lines.
  return rows.flatMap(row => wrapText(ctx, row.text, textWidth, true)
    .map((part, index) => (index ? indent : String(row.line).padStart(digits) + "  ") + part));
}

function wrapText(ctx: CanvasRenderingContext2D, text: string, width: number, code: boolean) {
  const output: string[] = [];
  const paragraphs = text.split(/\r\n?|\n/);
  for (const paragraph of paragraphs) {
    let line = "";
    let column = 0;
    const expanded = paragraph.includes("\t") ? Array.from(paragraph, char => {
      const columns = char === "\t" ? 4 - column % 4 : 1;
      column += columns;
      return char === "\t" ? " ".repeat(columns) : char;
    }).join("") : paragraph;
    const tokens = code ? [...expanded] : expanded.match(/[A-Za-z0-9_.+#-]+|[^\S\n]+|./gu) ?? [];
    for (const token of tokens) {
      if (ctx.measureText(line + token).width <= width) {
        line += token;
        continue;
      }
      if (line) {
        output.push(line);
        line = "";
      }
      if (ctx.measureText(token).width <= width) {
        line = token;
        continue;
      }
      for (const char of token) {
        if (line && ctx.measureText(line + char).width > width) {
          output.push(line);
          line = "";
        }
        line += char;
      }
    }
    output.push(line);
  }
  return output;
}

// Store each completed canvas page as a JPEG stream. Blob parts avoid rebuilding a large
// contiguous buffer on phones, and preserve CJK glyphs across PDF viewers.
function packPdf(pages: readonly Blob[], imageWidth: number, imageHeight: number) {
  const chunks: BlobPart[] = [];
  const offsets = [0];
  const encoder = new TextEncoder();
  let byteCount = 0;

  function append(value: string | Blob) {
    if (typeof value === "string") {
      const bytes = encoder.encode(value);
      chunks.push(bytes);
      byteCount += bytes.byteLength;
    } else {
      chunks.push(value);
      byteCount += value.size;
    }
  }

  function object(id: number, ...values: Array<string | Blob>) {
    offsets[id] = byteCount;
    append(`${id} 0 obj\n`);
    for (const value of values) append(value);
    append("\nendobj\n");
  }

  append("%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n");
  object(1, "<< /Type /Catalog /Pages 2 0 R >>");
  const kids = pages.map((_, index) => `${3 + index * 3} 0 R`).join(" ");
  object(2, `<< /Type /Pages /Count ${pages.length} /Kids [ ${kids} ] >>`);

  const paint = `q\n${pageWidth} 0 0 ${pageHeight} 0 0 cm\n/ScanPage Do\nQ\n`;
  for (const [index, jpeg] of pages.entries()) {
    const id = 3 + index * 3;
    object(id, `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageWidth} ${pageHeight}] /Resources << /XObject << /ScanPage ${id + 2} 0 R >> >> /Contents ${id + 1} 0 R >>`);
    object(id + 1, `<< /Length ${paint.length} >>\nstream\n${paint}endstream`);
    object(id + 2, `<< /Type /XObject /Subtype /Image /Width ${imageWidth} /Height ${imageHeight} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${jpeg.size} >>\nstream\n`, jpeg, "\nendstream");
  }

  const xref = byteCount;
  append(`xref\n0 ${offsets.length}\n0000000000 65535 f \n`);
  for (const offset of offsets.slice(1)) append(`${String(offset).padStart(10, "0")} 00000 n \n`);
  append(`trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`);
  return new Blob(chunks, { type: "application/pdf" });
}
