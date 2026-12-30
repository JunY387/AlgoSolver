import { Fragment } from "react";
import { formatLineRange, type EditorRow } from "./editor-collection";
import GuidedCode from "./guided-code";

export default function EditorLines({ rows, firstLine = 1, highlight, inferred, allowGaps }: {
  rows: readonly EditorRow[];
  firstLine?: number;
  highlight?: readonly [number, number];
  inferred?: ReadonlySet<number>;
  allowGaps?: boolean;
}) {
  return rows.map(({ line, text }, index) => {
    const expected = index ? rows[index - 1].line + 1 : firstLine;
    return (
      <Fragment key={line}>
        {line > expected && <div className="captured-editor-gap">
          <mark>{allowGaps ? "未拍到第 " : "待补拍第 "}{formatLineRange(expected, line - 1)} 行</mark>
        </div>}
        <div className="captured-editor-line" data-line={line} data-inferred={inferred?.has(line) || undefined}
          data-highlighted={highlight && line >= highlight[0] && line <= highlight[1] || undefined}>
          <span aria-label={"第 " + line + " 行" + (inferred?.has(line) ? "，AI 推测" : "")}>
            {inferred?.has(line) && <small>推测</small>}{line}
          </span>
          <GuidedCode text={text || "\u00a0"} />
        </div>
      </Fragment>
    );
  });
}
