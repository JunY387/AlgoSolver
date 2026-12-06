import { Fragment } from "react";
import { leadingIndent, tabColumns } from "./code-indent";
import { highlightPythonLines } from "./python-highlighting";
import type { PythonLine, PythonToken } from "./python-highlighting";
import "./python-code.css";

function GuidedLine({ text, tokens }: { text: string; tokens?: PythonToken[] }) {
  const { length, columns } = leadingIndent(text);
  const fullStops = Math.floor(columns / tabColumns);
  const guideLength = fullStops ? length : 0;
  let skip = guideLength;
  return (
    <>
      {guideLength > 0 && <span className="code-indent-guides" style={{ backgroundSize: `${fullStops * tabColumns}ch 100%` }}>
        {text.slice(0, length)}
      </span>}
      {tokens ? tokens.map((token, index) => {
        const value = token.text.slice(skip);
        skip = Math.max(0, skip - token.text.length);
        if (!value) return null;
        return token.kind ? <span key={index} data-token={token.kind}>{value}</span> : value;
      }) : text.slice(guideLength)}
    </>
  );
}

export function GuidedLineContent({ line }: { line: PythonLine }) {
  return <GuidedLine text={line.text} tokens={line.tokens} />;
}

export default function GuidedCode({ text, id, highlight = false }: { text: string; id?: string; highlight?: boolean }) {
  if (highlight) return (
    <code id={id} className="guided-code python-code">
      {highlightPythonLines(text).map((line, index) => (
        <Fragment key={index}><GuidedLineContent line={line} />{line.ending}</Fragment>
      ))}
    </code>
  );
  return (
    <code id={id} className="guided-code">
      {text.split(/(\r\n?|\n)/).map((part, index) => (
        <Fragment key={index}>{index % 2 ? part : <GuidedLine text={part} />}</Fragment>
      ))}
    </code>
  );
}
