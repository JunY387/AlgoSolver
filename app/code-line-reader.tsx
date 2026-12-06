import { useId, useLayoutEffect, useMemo, useRef } from "react";
import type { CSSProperties } from "react";
import { Volume2 } from "lucide-react";
import { codeLines } from "./spoken-code";
import GuidedCode, { GuidedLineContent } from "./guided-code";
import { highlightPythonLines } from "./python-highlighting";

type CodeLineReaderProps = {
  code: string;
  activeLine: number | null;
  onReadLine?: (line: number) => void;
};

function fitRowCount(widths: number[], columns: number) {
  return Math.max(1, widths.reduce((rows, width) => rows + Math.max(1, Math.ceil(width / columns)), 0));
}

export default function CodeLineReader({ code, activeLine, onReadLine }: CodeLineReaderProps) {
  const readerId = useId();
  const activeRow = useRef<HTMLButtonElement>(null);
  const interactive = onReadLine !== undefined;
  const highlighted = useMemo(() => interactive ? highlightPythonLines(code) : [], [code, interactive]);
  const lines = codeLines(code);
  const widths = lines.map(line => line.replace(/\t/g, "    ").replace(/[\u3000-\u9fff\uf900-\ufaff\uff01-\uff60]/g, "xx").length);
  const lineSizing = {
    "--code-fit-compact": fitRowCount(widths, 38),
    "--code-fit-normal": fitRowCount(widths, 52),
    "--code-fit-wide": fitRowCount(widths, 70),
  } as CSSProperties;

  useLayoutEffect(() => {
    const row = activeRow.current;
    if (!row) return;

    const reveal = () => row.scrollIntoView({ block: "nearest", inline: "nearest", behavior: "instant" });
    reveal();
    window.addEventListener("resize", reveal);
    return () => window.removeEventListener("resize", reveal);
  }, [activeLine, code, interactive]);

  if (!onReadLine) return <pre style={lineSizing} tabIndex={0}><GuidedCode text={code} highlight /></pre>;

  return (
    <>
      <div className="code-lines-hint"><Volume2 size={15} aria-hidden="true" /><span>点任意一行，从该行读到末尾</span></div>
      <div className="code-lines-scroll" role="region" aria-label="Python 代码" style={lineSizing} tabIndex={0}>
        <ol className="code-lines-list" role="list" aria-label="Python 代码行">
          {lines.map((text, index) => {
            const line = index + 1;
            const textId = `${readerId}-${line}`;
            return (
              <li key={line}>
                <button
                  type="button"
                  className="code-line-button"
                  ref={line === activeLine ? activeRow : undefined}
                  aria-label={`从第 ${line} 行开始朗读`}
                  aria-describedby={text.trim() ? textId : undefined}
                  aria-current={line === activeLine ? "true" : undefined}
                  onClick={() => onReadLine(line)}
                >
                  <span className="code-line-number" aria-hidden="true">{line}</span>
                  <code id={textId} className="guided-code python-code"><GuidedLineContent line={highlighted[index]} /></code>
                </button>
              </li>
            );
          })}
        </ol>
      </div>
    </>
  );
}
