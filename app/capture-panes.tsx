"use client";

import { useMemo, useState } from "react";
import type { ReactNode } from "react";
import type { EditorRow } from "./editor-collection";
import EditorLines from "./editor-lines";
import GuidedCode from "./guided-code";
import { pythonIndentNotice } from "./python-template-guard";
import FitColumns from "./display/fit-columns";
import "./display/single-screen.css";

type PaneProps = {
  label: string;
  photo?: string;
  photoLabel?: string;
  contentKey: string;
  children: ReactNode;
  action?: ReactNode;
};

function Pane({ label, photo, photoLabel, contentKey, children, action }: PaneProps) {
  const [showPhoto, setShowPhoto] = useState(false);
  const visiblePhoto = showPhoto && !!photo;
  return (
    <section className="display-pane" data-with-photo={visiblePhoto || undefined} aria-label={label}>
      <div className="display-pane-heading">
        <h2>{label}</h2>
        {photo && <button type="button" className="button secondary compact" aria-expanded={visiblePhoto}
          onClick={() => setShowPhoto(!showPhoto)}>{visiblePhoto ? "收起原图" : "查看原图"}</button>}
        {action}
      </div>
      {visiblePhoto && <div className="display-source-photo"><img src={photo} alt={photoLabel} /></div>}
      <FitColumns contentKey={contentKey}>{children}</FitColumns>
    </section>
  );
}

type CapturePanesProps = {
  title?: string;
  statement?: string;
  statementPhoto?: string;
  editorPhoto?: string;
  rows?: readonly EditorRow[];
  legacyCode?: string;
  collectingEditor?: boolean;
  answer?: string;
  choice?: boolean;
  onCopy?: () => void;
  copyMessage?: string;
};

export default function CapturePanes({ title, statement, statementPhoto, editorPhoto, rows = [], legacyCode,
  collectingEditor, answer, choice, onCopy, copyMessage }: CapturePanesProps) {
  const showAnswer = answer !== undefined || choice;
  const indentNotice = useMemo(() => answer && !choice ? pythonIndentNotice(answer) : "", [answer, choice]);
  return (
    <div className="display-columns">
      {showAnswer ? (
        <Pane label="答案" contentKey={answer ?? ""} action={answer && !choice && onCopy &&
          <button type="button" className="button secondary compact" onClick={onCopy}>{copyMessage || "复制代码"}</button>}>
          {indentNotice && <p className="message notice" role="status">{indentNotice}</p>}
          {choice ? <p>{answer || "正在等待答案。"}</p> : <pre className="display-solution"><GuidedCode text={answer ?? ""} /></pre>}
        </Pane>
      ) : (
        <Pane label="编辑器收录" photo={editorPhoto} photoLabel="当前编辑器实拍原图"
          contentKey={JSON.stringify([rows, legacyCode, collectingEditor])}>
          {rows.length ? <EditorLines rows={rows} /> : legacyCode?.trim()
            ? <pre className="display-solution"><GuidedCode text={legacyCode} /></pre>
            : <p>{collectingEditor ? "正在收录编辑器，已核对 0 行。" : "等待收录编辑器。"}</p>}
        </Pane>
      )}
      <Pane label="题面" photo={statementPhoto} photoLabel="本题首次收录的实拍原图"
        contentKey={JSON.stringify([title, statement])}>
        {title && <h1>{title}</h1>}
        <p className="preserve-lines">{statement || "等待收录题面。"}</p>
      </Pane>
    </div>
  );
}
