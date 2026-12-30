"use client";

import { useId, useState } from "react";
import { createPortal } from "react-dom";
import { ArrowLeft, MessageSquareText } from "lucide-react";
import "./code-analysis.css";

export type CodeAnalysis = {
  title?: string;
  approach?: string;
  complexity?: string;
};

function showPage(page: HTMLDialogElement | null) {
  if (page && !page.open) page.showModal();
}

export default function AnalysisButton({ analysis, inline = false }: { analysis: CodeAnalysis; inline?: boolean }) {
  const [reading, setReading] = useState(false);
  const heading = useId();
  const explanation = analysis.approach?.trim();
  const complexity = analysis.complexity?.trim();
  if (!explanation) return null;

  // The code, scroll position, line reader and live session stay mounted behind
  // this page. No second solve or navigation away from the camera is needed.
  return <>
    <button type="button" className={inline ? "analysis-trigger" : "button secondary compact analysis-trigger"}
      aria-haspopup="dialog" onClick={() => setReading(true)}>
      <MessageSquareText size={16} aria-hidden="true" />打开分析
    </button>
    {reading && createPortal(
      <dialog className="analysis-page" aria-labelledby={heading} ref={showPage}
        onClose={event => {
          // An analysis opened from history must not close the history detail.
          event.stopPropagation();
          setReading(false);
        }}>
        <header className="analysis-bar">
          <h1 id={heading}><MessageSquareText size={20} aria-hidden="true" />代码分析</h1>
          <button type="button" className="analysis-back" onClick={event => event.currentTarget.closest("dialog")?.close()}>
            <ArrowLeft size={18} aria-hidden="true" />返回代码
          </button>
        </header>
        <div className="analysis-scroll">
          <article className="analysis-reading">
            {analysis.title?.trim() && <h2>{analysis.title}</h2>}
            <h3>解题思路</h3>
            {explanation.split(/\n\s*\n/).map((paragraph, i) => <p key={i}>{paragraph}</p>)}
            {complexity && <div className="analysis-cost">
              <h3>时间与空间复杂度</h3>
              <p>{complexity}</p>
            </div>}
          </article>
        </div>
      </dialog>, document.body)}
  </>;
}
