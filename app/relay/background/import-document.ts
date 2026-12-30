/// <reference types="vite/client" />

import type { TextContent } from "pdfjs-dist/types/src/display/api";

const fileLimit = 5 * 1024 * 1024;
const textLimit = 96 * 1024;
const pageLimit = 40;

class InvalidDocument extends Error {}

function tooLong(): never {
  throw new InvalidDocument("提取出的正文超过 96 KiB。请精简文件，或直接粘贴需要的内容。");
}

function decode(bytes: Uint8Array) {
  const encoding = bytes[0] === 0xff && bytes[1] === 0xfe ? "utf-16le" :
    bytes[0] === 0xfe && bytes[1] === 0xff ? "utf-16be" : "utf-8";
  try {
    return new TextDecoder(encoding, { fatal: true }).decode(bytes);
  } catch {
    throw new InvalidDocument("无法识别文字编码。请另存为 UTF-8 文本，或直接粘贴正文。");
  }
}

async function readPdf(bytes: Uint8Array) {
  if (!new TextDecoder().decode(bytes.subarray(0, 5)).startsWith("%PDF-")) {
    throw new InvalidDocument("文件不是有效的 PDF，请重新导出。");
  }
  const { getDocument, GlobalWorkerOptions } = await import("pdfjs-dist/legacy/build/pdf.mjs");
  if (typeof window !== "undefined") {
    // Vite emits the worker alongside the app. Never load a parser from a CDN.
    const worker = await import("pdfjs-dist/legacy/build/pdf.worker.min.mjs?url");
    GlobalWorkerOptions.workerSrc = worker.default;
  }
  const task = getDocument({
    data: bytes, useWorkerFetch: false, useWasm: false, disableFontFace: true,
    useSystemFonts: false, maxImageSize: 0, verbosity: 0,
  });
  let text = "";
  try {
    const pdf = await task.promise;
    if (pdf.numPages > pageLimit) throw new InvalidDocument("PDF 最多支持 40 页，请只保留需要的页面。");
    for (let i = 1; i <= pdf.numPages; i++) {
      const page = await pdf.getPage(i);
      const stream: ReadableStream<TextContent> = page.streamTextContent();
      const reader = stream.getReader();
      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          for (const item of value.items) {
            if (!("str" in item)) continue;
            text += item.str + (item.hasEOL ? "\n" : "");
            if (text.length > textLimit) tooLong();
          }
        }
      } finally {
        reader.releaseLock();
        page.cleanup();
      }
      text += "\n";
    }
    if (!text.trim()) {
      throw new InvalidDocument("PDF 没有可提取的文字。扫描件请先做文字识别，或直接粘贴正文。");
    }
    return text;
  } catch (error) {
    if (error instanceof Error && error.name === "PasswordException") {
      throw new InvalidDocument("PDF 已设密码，请先在本机解除文件保护，或直接粘贴正文。");
    }
    throw error;
  } finally {
    await task.destroy();
  }
}

async function readDocx(bytes: Uint8Array) {
  const [{ unzipSync }, { SaxesParser }] = await Promise.all([import("fflate"), import("saxes")]);
  // Read only the main document. Ignore links, embedded files and external relationships.
  const body = "word/document.xml";
  let entries = 0, found = false;
  const { [body]: xml } = unzipSync(bytes, {
    filter(entry) {
      if (++entries > 4096) throw new InvalidDocument("DOCX 文件内容过于复杂，请直接粘贴正文。");
      if (entry.name !== body) return false;
      if (found || entry.originalSize > fileLimit || entry.size > fileLimit) {
        throw new InvalidDocument("DOCX 正文过大或格式异常，请重新导出。");
      }
      found = true;
      return true;
    },
  });
  if (!xml) throw new InvalidDocument("未找到 DOCX 正文，请另存为 Word 文档后重试。");

  const namespaces = new Set([
    "http://schemas.openxmlformats.org/wordprocessingml/2006/main",
    "http://purl.oclc.org/ooxml/wordprocessingml/main",
  ]);
  const parser = new SaxesParser({ xmlns: true });
  let text = "", insideText = false;
  parser.on("doctype", () => { throw new InvalidDocument("DOCX 包含不支持的文档定义，请重新导出。"); });
  parser.on("opentag", tag => {
    if (!namespaces.has(tag.uri)) return;
    if (tag.local === "t") insideText = true;
    if (tag.local === "tab") text += "\t";
    if (tag.local === "br" || tag.local === "cr") text += "\n";
  });
  parser.on("text", value => {
    if (insideText) text += value;
    if (text.length > textLimit) tooLong();
  });
  parser.on("closetag", tag => {
    if (!namespaces.has(tag.uri)) return;
    if (tag.local === "t") insideText = false;
    if (tag.local === "p") text += "\n";
  });
  parser.write(decode(xml)).close();
  return text;
}

/** Parse a user-selected document in memory, without uploading it or following links. */
export async function importDocument(file: File): Promise<string> {
  if (!file.size) throw new InvalidDocument("文件为空，请重新选择。");
  if (file.size > fileLimit) throw new InvalidDocument("文件超过 5 MiB，请精简后重试。");
  const extension = /\.(pdf|docx|txt|md)$/i.exec(file.name)?.[1].toLowerCase();
  if (!extension || file.type === "text/html") {
    throw new InvalidDocument("请选择 PDF、DOCX、TXT 或 Markdown（.md）文件。");
  }
  try {
    const bytes = new Uint8Array(await file.arrayBuffer());
    const raw = extension === "pdf" ? await readPdf(bytes) :
      extension === "docx" ? await readDocx(bytes) : decode(bytes);
    if (raw.length > textLimit) tooLong();
    const text = raw.split(/\r\n?|\n/).map(line => line.trimEnd()).join("\n").replace(/\n{3,}/g, "\n\n").trim();
    if (!text) throw new InvalidDocument("文件没有可用的文字，请检查内容或直接粘贴正文。");
    if (text.includes("\0") || text.includes("\ufffd")) {
      throw new InvalidDocument("提取的文字可能存在乱码，请重新导出文件，或直接粘贴正文。");
    }
    if (new TextEncoder().encode(text).length > textLimit) tooLong();
    return text;
  } catch (error) {
    if (error instanceof InvalidDocument) throw error;
    throw new InvalidDocument("无法读取此文件，请检查文件是否损坏或已加密，也可以直接粘贴正文。");
  }
}
