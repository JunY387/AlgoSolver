import { Fragment } from "react";
import { leadingIndent, tabColumns } from "./code-indent";

function GuidedLine({ text }: { text: string }) {
  const { length, columns } = leadingIndent(text);
  const fullStops = Math.floor(columns / tabColumns);
  if (!fullStops) return text;
  return (
    <>
      <span className="code-indent-guides" style={{ backgroundSize: `${fullStops * tabColumns}ch 100%` }}>
        {text.slice(0, length)}
      </span>{text.slice(length)}
    </>
  );
}

export default function GuidedCode({ text, id }: { text: string; id?: string }) {
  return (
    <code id={id} className="guided-code">
      {text.split(/(\r\n?|\n)/).map((part, index) => (
        <Fragment key={index}>{index % 2 ? part : <GuidedLine text={part} />}</Fragment>
      ))}
    </code>
  );
}
