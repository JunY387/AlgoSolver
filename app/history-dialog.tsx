"use client";

import { useRef, useState } from "react";
import type { RefObject } from "react";
import { ArrowLeft, ChevronRight, Download, History, LoaderCircle, X } from "lucide-react";
import AnalysisButton from "./code-analysis";
import EditorLines from "./editor-lines";
import GuidedCode from "./guided-code";
import ReadCodeResult, { SourcePreview } from "./read-code-result";
import { useScanHistory } from "./scan-history";
import type { HistoryRecord } from "./scan-history";
import "./history-dialog.css";

const statusLabels = { collecting: "已收录题面", solving: "等待答案", failed: "未解答", solved: "已解答" };
const readingLabels = { collecting: "已收录代码", solving: "正在解析", failed: "解析未完成", solved: "已解析" };
const dateFormat = new Intl.DateTimeFormat("zh-CN", { dateStyle: "short", timeStyle: "short" });

function recordTitle(record: HistoryRecord) {
  return record.title || (record.readingCode ? "代码阅读" : record.number || "未命名题目");
}

function recordStatus(record: HistoryRecord) {
  if (!record.readingCode) return statusLabels[record.phase];
  const source = record.stitched ? "AI 拼接稿" : record.unnumbered ? "收录序号" : "";
  return ["看题", source, record.frameCount ? `${record.frameCount} 屏` : "", readingLabels[record.phase]]
    .filter(Boolean).join(" · ");
}

function ArchivePhoto({ detail }: { detail: HistoryRecord }) {
  if (!detail.statementPhoto) return null;
  const label = detail.readingCode ? "代码原图" : "题面原图";
  return <details className="archive-photo"><summary>查看{label}</summary>
    {/* eslint-disable-next-line @next/next/no-img-element -- Local data URL stored with the scan, with no remote loader. */}
    <img src={detail.statementPhoto} alt={"扫描时的" + label} loading="lazy" />
  </details>;
}

function ReadingDetail({ detail }: { detail: HistoryRecord }) {
  return <div className="archive-reading">
    {detail.code ? <ReadCodeResult code={detail.code} firstLine={detail.stitched ? 1 : detail.firstLine} analysis={detail} />
      : detail.sourceRows?.length || detail.readFrames?.length || detail.frameCount
      ? <SourcePreview rows={detail.sourceRows ?? []} firstLine={detail.firstLine} unnumbered={detail.unnumbered}
          readFrames={detail.readFrames} frameCount={detail.frameCount} />
      : <p>暂无已收录的代码。</p>}
    {!detail.readFrames?.length && !detail.stitched && <ArchivePhoto detail={detail} />}
  </div>;
}

function ProblemDetail({ detail }: { detail: HistoryRecord }) {
  return <>
    <section><h3>原题</h3>
      {detail.statement && <p className="preserve-lines">{detail.statement}</p>}
      {!detail.statement && !detail.statementPhoto && <p>{detail.summary || "未收录题面文字。"}</p>}
      {!!detail.options?.length && <ul className="archive-options">{detail.options.map(option =>
        <li key={option.label}><strong>{option.label}.</strong> {option.text}</li>)}</ul>}
      <ArchivePhoto detail={detail} />
      {!!detail.sourceRows?.length && <details className="archive-photo">
        <summary>查看编辑器收录原文</summary>
        <div className="code-block read-listing"><EditorLines rows={detail.sourceRows} allowGaps /></div>
      </details>}
    </section>
    <section>
      {detail.code && detail.message && <p className="message notice" role="status">{detail.message}</p>}
      {detail.code ? <><h3>Python 代码</h3><div className="code-block"><pre tabIndex={0}><GuidedCode text={detail.code} highlight /></pre></div></>
        : <><h3>答案</h3><p>{detail.selectedOptions?.length ? detail.selectedOptions.join("、") : "尚未生成答案。"}</p></>}
      {detail.phase === "solved" && detail.code && <AnalysisButton analysis={detail} />}
    </section>
  </>;
}

export function HistoryButton({ onClick }: { onClick: () => void }) {
  return <button type="button" className="button secondary compact" aria-haspopup="dialog" onClick={onClick}>
    <History size={16} aria-hidden="true" />历史记录
  </button>;
}

type HistoryDialogProps = {
  dialogRef: RefObject<HTMLDialogElement | null>;
  onReviewAnswer?: (record: HistoryRecord) => void;
};

export default function HistoryDialog({ dialogRef, onReviewAnswer }: HistoryDialogProps) {
  const { records, loading, error } = useScanHistory();
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [exporting, setExporting] = useState<"all" | "one" | "markdown" | null>(null);
  const [exportError, setExportError] = useState("");
  const entryButtons = useRef(new Map<string, HTMLButtonElement>());
  const backButton = useRef<HTMLButtonElement>(null);
  const detail = records.find(record => record.id === selectedId);

  async function download(one?: HistoryRecord, format: "pdf" | "markdown" = "pdf") {
    if (exporting || !records.length) return;
    setExporting(format === "markdown" ? "markdown" : one ? "one" : "all");
    setExportError("");
    try {
      const { downloadHistoryPdf, downloadReadCodeMarkdown } = await import("./session-pdf");
      if (format === "markdown" && one) downloadReadCodeMarkdown(one);
      else await downloadHistoryPdf(one ? [one] : records);
    } catch (failure) {
      setExportError(failure instanceof Error ? failure.message : "导出失败，请重试。");
    } finally {
      setExporting(null);
    }
  }

  function openRecord(record: HistoryRecord) {
    setSelectedId(record.id);
    setExportError("");
    requestAnimationFrame(() => backButton.current?.focus());
  }

  function showList() {
    setSelectedId(null);
    setExportError("");
    if (selectedId) requestAnimationFrame(() => entryButtons.current.get(selectedId)?.focus());
  }

  return <dialog className="archive-dialog" aria-labelledby="archive-title" ref={dialogRef}
    onClose={() => { setSelectedId(null); setExportError(""); }}>
    <div className="archive-shell">
      <header className="archive-header">
        <h2 id="archive-title"><History size={20} aria-hidden="true" />历史记录</h2>
        <button type="button" className="button primary compact" disabled={!!exporting || loading || !records.length}
          onClick={() => void download()}>
          {exporting === "all" ? <LoaderCircle className="spinner" size={16} /> : <Download size={16} />}
          {exporting === "all" ? "正在生成 PDF" : "下载全部 PDF"}
        </button>
        <button type="button" className="icon-button" aria-label="关闭历史记录" onClick={() => dialogRef.current?.close()}><X size={21} /></button>
      </header>
      {error && <p className="archive-error" role="alert">{error}</p>}
      {exportError && <p className="archive-error" role="alert">{exportError}</p>}
      {detail ? <div className="archive-detail" key={detail.id}>
        <div className="archive-detail-actions">
          <button type="button" className="button secondary compact" ref={backButton} aria-label="返回历史列表" onClick={showList}>
            <ArrowLeft size={16} />返回列表
          </button>
          {detail.readingCode && (detail.code || !!detail.sourceRows?.length) && <button type="button"
            className="button secondary compact" disabled={!!exporting} onClick={() => void download(detail, "markdown")}>
            {exporting === "markdown" ? <LoaderCircle className="spinner" size={16} /> : <Download size={16} />}
            下载 Markdown
          </button>}
          <button type="button" className="button secondary compact" disabled={!!exporting} onClick={() => void download(detail)}>
            {exporting === "one" ? <LoaderCircle className="spinner" size={16} /> : <Download size={16} />}
            {exporting === "one" ? "正在生成 PDF" : detail.readingCode ? "下载 PDF" : "下载本题 PDF"}
          </button>
        </div>
        {!(detail.readingCode && detail.code && detail.title) && <h2>{recordTitle(detail)}</h2>}
        <p className="archive-meta"><time dateTime={new Date(detail.savedAt).toISOString()}>{dateFormat.format(detail.savedAt)}</time> · {recordStatus(detail)}</p>
        {detail.readingCode ? <ReadingDetail detail={detail} /> : <ProblemDetail detail={detail} />}
        {onReviewAnswer && detail.phase === "solved" && <button className="button secondary compact" type="button"
          onClick={() => { dialogRef.current?.close(); onReviewAnswer(detail); }}>
          {detail.readingCode ? "进入看题界面" : "进入解题界面"}
        </button>}
      </div> : <div className="archive-list">
        {loading && !records.length ? <p role="status">正在读取历史记录…</p> : !records.length ?
          <p>暂无扫描记录。</p> :
          <><p className="archive-meta" role="status">{loading ? "正在同步历史记录…" : `共 ${records.length} 条记录`}</p>
            <ul>{records.map(record => <li key={record.id}>
              <button type="button" className="archive-entry" ref={button => {
                if (button) entryButtons.current.set(record.id, button); else entryButtons.current.delete(record.id);
              }} onClick={() => openRecord(record)}>
                <span><strong>{recordTitle(record)}</strong><small><time dateTime={new Date(record.savedAt).toISOString()}>{dateFormat.format(record.savedAt)}</time> · {recordStatus(record)}</small></span>
                <ChevronRight size={18} aria-hidden="true" />
              </button>
            </li>)}</ul></>}
      </div>}
    </div>
  </dialog>;
}
