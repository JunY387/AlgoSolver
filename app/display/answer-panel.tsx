"use client";

import { Fragment, useLayoutEffect, useMemo, useRef } from "react";
import { Copy } from "lucide-react";
import { GuidedLineContent } from "../guided-code";
import { highlightPythonLines } from "../python-highlighting";
import { pythonIndentNotice } from "../python-template-guard";
import "./single-screen.css";

type AnswerPanelProps = {
  code: string;
  notice?: string;
  onCopy?: () => void;
  copyMessage?: string;
  activeLine?: number | null;
  onReadLine?: (line: number) => void;
};

export default function AnswerPanel({ code, notice, onCopy, copyMessage, activeLine, onReadLine }: AnswerPanelProps) {
  const frameRef = useRef<HTMLPreElement>(null);
  const lines = useMemo(() => highlightPythonLines(code), [code]);
  const advisory = useMemo(() => notice ?? pythonIndentNotice(code), [code, notice]);
  const split = Math.ceil(lines.length / 2);

  useLayoutEffect(() => {
    const frame = frameRef.current;
    if (!frame) return;
    const pages = Array.from(frame.querySelectorAll<HTMLElement>(".answer-page"));
    let pending = 0;
    let disposed = false;

    function fit() {
      if (!frame || disposed || !frame.clientWidth || !frame.clientHeight) return;
      frame.style.setProperty("--answer-ink-scale", "1");
      const availableScale = (fontSize: number) => {
        frame.style.fontSize = fontSize + "px";
        let scale = 1;
        for (const page of pages) {
          const bounds = page.getBoundingClientRect();
          const ink = page.firstElementChild!.getBoundingClientRect();
          if (ink.width) scale = Math.min(scale, bounds.width / ink.width);
          if (ink.height) scale = Math.min(scale, bounds.height / ink.height);
        }
        return scale;
      };
      const maxSize = 20;
      const ratio = availableScale(maxSize);
      if (ratio < 1) {
        // Remeasure at the target size: integer font metrics and minimum font
        // sizes can otherwise leave a long source line sticking into page two.
        const correction = availableScale(Math.max(.1, maxSize * ratio));
        frame.style.setProperty("--answer-ink-scale", String(correction));
      }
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
  }, [code]);

  return (
    <section className="display-answer-area" data-code-theme="dark" aria-label="答案">
      <div className="answer-panel-heading">
        <h2>Python</h2>
        {onCopy && <button type="button" onClick={onCopy}><Copy size={15} aria-hidden="true" />{copyMessage || "复制代码"}</button>}
      </div>
      {advisory && <p className="answer-panel-notice" role="status">{advisory}</p>}
      <pre ref={frameRef} className="answer-spread"><code className="guided-code python-code">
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
