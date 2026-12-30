import { readLocatedRows } from "./editor-image-rows";
import { collectEditorPage, editorGapMessage, formatLineRange, startEditorCollection } from "./editor-collection";
import { joinDocument, readDocumentLines } from "./document-join";
import type { ScanEntry } from "./scan-session";

export type ReadFrame = { image?: string; lines?: string[]; numbers?: number[] };
export const maxReadFrames = 64;

type Capture = {
  entry: ScanEntry;
  message: string;
  outcome: "detected" | "ignored" | "unreadable";
  pause?: boolean;
};

// The list of shots is the source of truth. The in-browser preview is only
// the subset that can be aligned without guessing. Never send it in place
// of the individual pages, even if the preview looks complete.
export function collectReadFrame(entry: ScanEntry, raw: unknown, image: string | undefined, manual: boolean): Capture {
  const { frame, first, last, clipped } = decodeFrame(raw, image);
  return appendFrame(entry, frame, manual, first, last, clipped);
}

function decodeFrame(raw: unknown, image?: string) {
  const data = raw && typeof raw === "object" ? raw as Record<string, unknown> : {};
  const plain = data.status === "visible" && data.unnumbered === true ? readDocumentLines(data.lines) : null;
  const first = Number(data.firstLine), last = Number(data.lastLine);
  const validBounds = data.unnumbered !== true && typeof data.firstLine === "number" && typeof data.lastLine === "number" &&
    Number.isSafeInteger(first) && first > 0 && Number.isSafeInteger(last) && last >= first;
  const rows = data.status === "visible" && validBounds
    ? readLocatedRows(data.rows).filter(row => row.line >= first && row.line <= last) : [];
  const lines = plain ?? (rows.length ? readDocumentLines(rows.map(row => row.text)) : null);
  const numbered = !!lines && !plain;
  const frame: ReadFrame = { ...(image && { image }), ...(lines && { lines }), ...(numbered && { numbers: rows.map(row => row.line) }) };
  return { frame, first, last, clipped: !!plain && typeof data.message === "string" && !!data.message };
}

// A delayed transcription can finish after later shots. Rebuild only the
// local preview in capture order. Preserve every other frame by identity.
export function enrichReadFrame(entry: ScanEntry, target: ReadFrame, raw: unknown): Capture | undefined {
  if (entry.phase !== "collecting" || !entry.readFrames?.includes(target)) return;
  const result = decodeFrame(raw, target.image);
  if (!result.frame.lines) return;
  let current: ScanEntry = { ...entry, readFrames: [], editorCollection: undefined, unnumbered: undefined, separatePages: undefined };
  let update: Capture | undefined;
  for (const frame of entry.readFrames) {
    update = frame === target
      ? appendFrame(current, result.frame, true, result.first, result.last, result.clipped)
      : appendFrame(current, frame, true);
    current = update.entry;
  }
  return update;
}

function appendFrame(entry: ScanEntry, frame: ReadFrame, manual: boolean, first?: number, last?: number, clipped = false): Capture {
  const captured = entry.readFrames ?? [];
  const skip = (message: string, pause = false): Capture => ({ entry, message, pause, outcome: "ignored" });
  if (captured.length >= maxReadFrames) return skip("本段已达到 64 屏，请先解析或撤销一屏。", true);

  const { image, lines, numbers } = frame;
  const plain = !numbers && lines;
  if (!lines && !image) return { entry, message: "未能保存这一屏，请重新拍摄。", outcome: "unreadable" };
  if (!manual && !lines) {
    return { entry, message: "自动续扫没有读清。点「加录代码」即可将画面交给 AI。", outcome: "unreadable" };
  }

  let collection = entry.editorCollection ?? startEditorCollection();
  let separatePages = entry.separatePages;
  let message = "";
  let duplicate = false;
  const mixed = collection.rows.length > 0 && !!entry.unnumbered !== !!plain;
  if (!lines || mixed) {
    separatePages = true;
    message = !lines ? "已保留画面，解析时由 AI 直接读取。" : "行号格式变化，已保留整屏供 AI 拼接。";
  } else if (plain) {
    const prior = collection.rows.map(row => row.text);
    const result = prior.length ? joinDocument(prior, plain) : undefined;
    if (!result || result.kind === "merged") {
      const joined = result ? result.lines : plain;
      collection = { ...collection, frames: collection.frames + 1,
        rows: joined.map((text, index) => ({ line: index + 1, text })) };
      message = result ? `预览已合并 ${result.overlap} 行重叠内容。` : "无行号代码已收录，可继续翻页。";
    } else if (result.kind === "duplicate") {
      duplicate = true;
    } else {
      separatePages = true;
      message = "重叠不明确，已分屏保存，解析时由 AI 判断衔接。";
    }
  } else {
    const rows = lines.map((text, index) => ({ line: numbers![index], text }));
    const existing = new Map(collection.rows.map(row => [row.line, row.text]));
    const conflict = rows.some(row => existing.has(row.line) && existing.get(row.line) !== row.text);
    if (conflict && !manual) return skip("同一行出现不同代码，自动续扫已暂停。点「加录代码」可保留这一屏。", true);
    const next = collectEditorPage(collection, {
      firstLine: first ?? rows[0].line, lastLine: last ?? rows.at(-1)!.line, rows, atEnd: false, mode: "unknown" }, true);
    duplicate = !conflict && next === collection;
    const collected = new Map(next.rows.map(row => [row.line, row.text]));
    if (conflict || rows.some(row => collected.get(row.line) !== row.text)) {
      separatePages = true;
      message = "已保留两屏的内容差异，解析时由 AI 核对。";
    } else {
      collection = next;
      message = editorGapMessage(next, true) || `已核对第 ${formatLineRange(next.rows[0].line, next.rows.at(-1)!.line)} 行。`;
    }
  }
  if (duplicate && !manual) return skip("已收录相同代码，自动续扫没有重复加录。");
  if (duplicate) message = "已保留这次拍摄，预览未重复添加相同行。";
  if (clipped) message += "边缘有半行，已保留图片。";
  const frameCount = captured.length + 1;
  const full = frameCount >= maxReadFrames;
  return {
    entry: { ...entry, readingCode: true, phase: "collecting", answer: undefined, error: undefined, needsMore: undefined,
      editorCollection: collection, editorPhoto: image && image.length <= 180_000 ? image : undefined, firstLine: collection.observedFrom ?? collection.rows[0]?.line,
      unnumbered: entry.unnumbered || (!entry.editorCollection?.rows.length && !!plain) || undefined,
      frameCount, readFrames: [...captured, frame], separatePages },
    message: `已收录 ${frameCount} 屏。` + (full ? "本段已满，请先解析或撤销一屏。" : message),
    pause: full, outcome: "detected",
  };
}
