"use client";

import { useRef, useState } from "react";
import type { RefObject } from "react";
import { ArrowLeft, ChevronRight, Download, History, LoaderCircle, X } from "lucide-react";
import GuidedCode from "./guided-code";
import { useScanHistory } from "./scan-history";
import type { HistoryRecord } from "./scan-history";
import "./history-dialog.css";

const statusLabels = { collecting: "已收录题面", solving: "等待答案", failed: "未解答", solved: "已解答" };
const dateFormat = new Intl.DateTimeFormat("zh-CN", { dateStyle: "short", timeStyle: "short" });

function recordTitle(record: HistoryRecord) {
  return record.title || record.number || "未命名题目";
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
  const [exporting, setExporting] = useState<"all" | "one" | null>(null);
  const [exportError, setExportError] = useState("");
  const entryButtons = useRef(new Map<string, HTMLButtonElement>());
  const backButton = useRef<HTMLButtonElement>(null);
  const detail = records.find(record => record.id === selectedId);

  async function download(one?: HistoryRecord) {
    if (exporting || !records.length) return;
    setExporting(one ? "one" : "all");
    setExportError("");
    try {
      const { downloadHistoryPdf } = await import("./session-pdf");
      await downloadHistoryPdf(one ? [one] : records);
    } catch (failure) {
      setExportError(failure instanceof Error ? failure.message : "生成 PDF 失败，请重试。");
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
          <button type="button" className="button secondary compact" disabled={!!exporting} onClick={() => void download(detail)}>
            {exporting === "one" ? <LoaderCircle className="spinner" size={16} /> : <Download size={16} />}
            {exporting === "one" ? "正在生成 PDF" : "下载本题 PDF"}
          </button>
        </div>
        <h2>{recordTitle(detail)}</h2>
        <p className="archive-meta"><time dateTime={new Date(detail.savedAt).toISOString()}>{dateFormat.format(detail.savedAt)}</time> · {statusLabels[detail.phase]}</p>
        <section><h3>原题</h3>
          {detail.statement && <p className="preserve-lines">{detail.statement}</p>}
          {!detail.statement && !detail.statementPhoto && <p>{detail.summary || "未收录题面文字。"}</p>}
          {!!detail.options?.length && <ul className="archive-options">{detail.options.map(option =>
            <li key={option.label}><strong>{option.label}.</strong> {option.text}</li>)}</ul>}
          {detail.statementPhoto && <details className="archive-photo"><summary>查看题面原图</summary>
            <img src={detail.statementPhoto} alt="扫描时的题面原图" loading="lazy" /></details>}
        </section>
        <section>
          {detail.code ? <><h3>Python 代码</h3><div className="code-block"><pre tabIndex={0}><GuidedCode text={detail.code} highlight /></pre></div></>
            : <><h3>答案</h3><p>{detail.selectedOptions?.length ? detail.selectedOptions.join("、") : "尚未生成答案。"}</p></>}
          {onReviewAnswer && detail.phase === "solved" && <button className="button secondary compact" type="button"
            onClick={() => { dialogRef.current?.close(); onReviewAnswer(detail); }}>进入解题界面</button>}
        </section>
      </div> : <div className="archive-list">
        {loading && !records.length ? <p role="status">正在读取历史记录…</p> : !records.length ?
          <p>暂无扫描记录。</p> :
          <><p className="archive-meta" role="status">{loading ? "正在同步历史记录…" : `共 ${records.length} 道题`}</p>
            <ul>{records.map(record => <li key={record.id}>
              <button type="button" className="archive-entry" ref={button => {
                if (button) entryButtons.current.set(record.id, button); else entryButtons.current.delete(record.id);
              }} onClick={() => openRecord(record)}>
                <span><strong>{recordTitle(record)}</strong><small><time dateTime={new Date(record.savedAt).toISOString()}>{dateFormat.format(record.savedAt)}</time> · {statusLabels[record.phase]}</small></span>
                <ChevronRight size={18} aria-hidden="true" />
              </button>
            </li>)}</ul></>}
      </div>}
    </div>
  </dialog>;
}
