"use client";

import { Fragment, useLayoutEffect, useMemo, useRef, useState } from "react";
import AnalysisButton, { type CodeAnalysis } from "../code-analysis";
import { Copy } from "lucide-react";
import { GuidedLineContent } from "../guided-code";
import { highlightPythonLines } from "../python-highlighting";
import { pythonIndentNotice } from "../python-template-guard";
import "./single-screen.css";

type AnswerPanelProps = {
  code: string;
  analysis?: CodeAnalysis;
  notice?: string;
  onCopy?: () => void;
  copyMessage?: string;
  activeLine?: number | null;
  onReadLine?: (line: number) => void;
};

export default function AnswerPanel({ code, analysis, notice, onCopy, copyMessage, activeLine, onReadLine }: AnswerPanelProps) {
  const frameRef = useRef<HTMLPreElement>(null);
  const lines = useMemo(() => highlightPythonLines(code), [code]);
  const advisory = useMemo(() => notice ?? pythonIndentNotice(code), [code, notice]);
  const [capacity, setCapacity] = useState(Infinity);
  const split = Math.min(capacity, lines.length);
  const interactive = !!onReadLine;

  useLayoutEffect(() => {
    const frame = frameRef.current;
    if (!frame) return;
    const spread = frame.querySelector<HTMLElement>("code")!;
    const inks = Array.from(spread.querySelectorAll<HTMLElement>(".answer-page-ink"));
    let pending = 0;
    let disposed = false;

    function fit() {
      if (!frame || disposed || !frame.clientWidth || !frame.clientHeight) return;
      frame.style.setProperty("--answer-ink-scale", "1");
      const { width, height } = spread.getBoundingClientRect();
      if (!width || !height) return;
      const gap = parseFloat(getComputedStyle(spread).columnGap);
      const columnWidth = (width - gap) / 2;
      const minimumRows = Math.ceil(lines.length / 2);
      const measure = (fontSize: number) => {
        frame.style.fontSize = fontSize + "px";
        const longest = Math.max(1, ...inks.map(ink => ink.getBoundingClientRect().width));
        const rowHeight = spread.querySelector(".answer-code-row")!.getBoundingClientRect().height;
        return { longest, rowHeight };
      };
      const base = measure(20);
      if (!base.rowHeight) return;
      const single = Math.min(1, width / base.longest, height / (lines.length * base.rowHeight));
      const double = Math.min(1, columnWidth / base.longest, height / (minimumRows * base.rowHeight));
      // Use a second column only when it makes the code more readable.
      const needsRight = double > single;
      const ratio = needsRight ? double : single;
      const measured = ratio < 1 ? measure(Math.max(.1, 20 * ratio)) : base;
      const rowsToFit = needsRight ? minimumRows : lines.length;
      const scale = Math.min(1, (needsRight ? columnWidth : width) / measured.longest,
        height / (rowsToFit * measured.rowHeight));
      frame.style.setProperty("--answer-ink-scale", String(scale));
      const rowsThatFit = Math.floor(height / (measured.rowHeight * scale));
      setCapacity(needsRight ? Math.max(minimumRows, rowsThatFit) : lines.length);
    }

    function schedule() {
      if (disposed) return;
      cancelAnimationFrame(pending);
      pending = requestAnimationFrame(fit);
    }
    const observer = new ResizeObserver(schedule);
    observer.observe(frame);
    void document.fonts.ready.then(schedule);
    fit();
    return () => {
      disposed = true;
      observer.disconnect();
      cancelAnimationFrame(pending);
    };
  }, [lines, interactive]);

  return (
    <section className="display-answer-area" data-code-theme="dark" aria-label="答案">
      <div className="answer-panel-heading">
        <h2>Python</h2>
        <div className="answer-actions-inline">
          {analysis && <AnalysisButton analysis={analysis} inline />}
          {onCopy && <button type="button" onClick={onCopy}><Copy size={15} aria-hidden="true" />{copyMessage || "复制代码"}</button>}
        </div>
      </div>
      {advisory && <p className="answer-panel-notice" role="status">{advisory}</p>}
      <pre ref={frameRef} className="answer-spread"><code className="guided-code python-code"
        data-single-page={split === lines.length || undefined}>
        {[lines.slice(0, split), lines.slice(split)].map((page, side) => (
          <span className="answer-page" key={side}><span className="answer-page-ink">{page.map((line, index) => {
            const number = (side ? split : 0) + index + 1;
            return <Fragment key={number}>{onReadLine ? (
              <button type="button" className="answer-code-row" data-line={number} aria-label={`朗读第 ${number} 行`}
                aria-current={activeLine === number ? "true" : undefined} onClick={() => onReadLine(number)}>
                <GuidedLineContent line={line} />
              </button>
            ) : <span className="answer-code-row" data-line={number}><GuidedLineContent line={line} /></span>}{line.ending}</Fragment>;
          })}</span></span>
        ))}
      </code></pre>
    </section>
  );
}
