"use client";

import { useState } from "react";
import type { ReactNode } from "react";
import type { EditorRow } from "./editor-collection";
import EditorLines from "./editor-lines";
import ReadCodeResult, { SourcePreview } from "./read-code-result";
import GuidedCode from "./guided-code";
import type { CodeAnalysis } from "./code-analysis";
import type { ReadFrame } from "./document-capture";
import AnswerPanel from "./display/answer-panel";
import FitColumns from "./display/fit-columns";
import "./display/single-screen.css";

type PaneProps = {
  label: string;
  photo?: string;
  photoLabel?: string;
  contentKey: string;
  children: ReactNode;
};

function Pane({ label, photo, photoLabel, contentKey, children }: PaneProps) {
  const [showPhoto, setShowPhoto] = useState(false);
  const visiblePhoto = showPhoto && !!photo;
  return (
    <section className="display-pane" data-with-photo={visiblePhoto || undefined} aria-label={label}>
      <div className="display-pane-heading">
        <h2>{label}</h2>
        {photo && <button type="button" className="button secondary compact" aria-expanded={visiblePhoto}
          onClick={() => setShowPhoto(!showPhoto)}>{visiblePhoto ? "收起原图" : "查看原图"}</button>}
      </div>
      {/* eslint-disable-next-line @next/next/no-img-element -- Camera preview stored as a local data URL. */}
      {visiblePhoto && <div className="display-source-photo"><img src={photo} alt={photoLabel} /></div>}
      <FitColumns contentKey={contentKey}>{children}</FitColumns>
    </section>
  );
}

type CapturePanesProps = {
  stage?: "statement" | "editor" | "solving" | "solved" | "failed";
  title?: string;
  statement?: string;
  statementPhoto?: string;
  editorPhoto?: string;
  rows?: readonly EditorRow[];
  legacyCode?: string;
  collectingEditor?: boolean;
  answer?: string;
  analysis?: CodeAnalysis & { summary?: string; message?: string };
  unnumbered?: boolean;
  frameCount?: number;
  readFrames?: readonly ReadFrame[];
  separatePages?: boolean;
  readingCode?: boolean;
  firstLine?: number;
  choice?: boolean;
  onCopy?: () => void;
  copyMessage?: string;
};

export default function CapturePanes({ stage, title, statement, statementPhoto, editorPhoto, rows = [], legacyCode,
  collectingEditor, answer, analysis, unnumbered, frameCount, readFrames, separatePages, readingCode, firstLine, choice, onCopy, copyMessage }: CapturePanesProps) {
  const currentStage = stage ?? (answer !== undefined ? "solved" : collectingEditor ? "editor" : "statement");
  if (readingCode) {
    return currentStage === "solved" && answer !== undefined && analysis
      ? <ReadCodeResult code={answer} firstLine={firstLine} analysis={{ ...analysis, readFrames }} />
      : <SourcePreview rows={rows} firstLine={firstLine} photo={editorPhoto} unnumbered={unnumbered}
        readFrames={readFrames} frameCount={frameCount} separatePages={separatePages} pending={currentStage === "solving"} />;
  }
  if (currentStage === "solved" && !choice && answer !== undefined) {
    return <AnswerPanel code={answer} analysis={analysis} notice={analysis?.message || undefined} onCopy={onCopy} copyMessage={copyMessage} />;
  }
  const showStatement = currentStage === "statement";
  return (
    <div className="display-columns" data-single-pane={!showStatement || undefined}>
      {choice || currentStage === "solving" ? (
        <Pane label="答案" contentKey={answer ?? currentStage}>
          <p>{answer || (currentStage === "solving" ? "正在解题…" : "正在等待答案。")}</p>
        </Pane>
      ) : (
        <Pane label="编辑器收录" photo={editorPhoto} photoLabel="当前编辑器实拍原图"
          contentKey={JSON.stringify([rows, legacyCode, collectingEditor])}>
          {rows.length ? <EditorLines rows={rows} allowGaps /> : legacyCode?.trim()
            ? <pre className="display-solution"><GuidedCode text={legacyCode} /></pre>
            : <p>{collectingEditor ? "正在收录编辑器，已核对 0 行。" : "等待收录编辑器。"}</p>}
        </Pane>
      )}
      {showStatement && <Pane label="题面" photo={statementPhoto} photoLabel="本题最近一次收录的实拍原图"
        contentKey={JSON.stringify([title, statement])}>
        {title && <h1>{title}</h1>}
        <p className="preserve-lines">{statement || "等待收录题面。"}</p>
      </Pane>}
    </div>
  );
}
