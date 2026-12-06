import type { EditorRow } from "./editor-collection";
import GuidedCode from "./guided-code";

export default function EditorLines({ rows }: { rows: readonly EditorRow[] }) {
  return rows.map(({ line, text }) => (
    <div className="captured-editor-line" key={line}>
      <span aria-label={"第 " + line + " 行"}>{line}</span>
      <GuidedCode text={text || "\u00a0"} />
    </div>
  ));
}
