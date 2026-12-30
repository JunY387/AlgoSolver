"use client";

import { useLayoutEffect, useMemo, useRef, useState } from "react";
import type { RefObject } from "react";
import { ArrowLeft, ChevronDown, ChevronUp, CodeXml, Copy, MessageSquareText } from "lucide-react";
import type { CodeAnalysis } from "./code-analysis";
import type { ReadFrame } from "./document-capture";
import { formatLineRange, type EditorRow } from "./editor-collection";
import EditorLines from "./editor-lines";
import "./read-code.css";

type Range = readonly [number, number];

function PageButtons({ pane }: { pane: RefObject<HTMLDivElement | null> }) {
  function move(direction: number) {
    const node = pane.current;
    if (node) node.scrollBy({ top: direction * Math.max(40, node.clientHeight - 50) });
  }
  return <div className="source-paging">
    <button type="button" onClick={() => move(-1)} title="上一屏" aria-label="上一屏"><ChevronUp size={18} /></button>
    <button type="button" onClick={() => move(1)} title="下一屏" aria-label="下一屏"><ChevronDown size={18} /></button>
  </div>;
}

type CaptureInfo = {
  readFrames?: readonly ReadFrame[];
  frameCount?: number;
  unnumbered?: boolean;
  separatePages?: boolean;
};

function FrameReader({ frames, onBack, backLabel }: {
  frames: readonly ReadFrame[]; onBack: () => void; backLabel: string;
}) {
  const [position, move] = useState(frames.length - 1);
  const [text, showText] = useState(false);
  const current = Math.min(position, frames.length - 1);
  const frame = frames[current];
  const original = frame.image && (!text || !frame.lines?.length);
  return <>
    <div className="read-bar">
      <strong>实拍第 {current + 1} / {frames.length} 屏</strong>
      <button type="button" disabled={!current} onClick={() => move(current - 1)}>上一张</button>
      <button type="button" disabled={current === frames.length - 1} onClick={() => move(current + 1)}>下一张</button>
      {frame.image && frame.lines?.length && <button type="button" onClick={() => showText(!text)}>
        {original ? "识别文字" : "实拍图"}
      </button>}
      <button type="button" className="read-toggle" onClick={onBack}>{backLabel}</button>
    </div>
    {original
      // eslint-disable-next-line @next/next/no-img-element -- Local camera frame.
      ? <img className="read-photo" src={frame.image} alt={`第 ${current + 1} 屏实拍图`} />
      : <div className="read-listing" key={current}>
        {frame.numbers ? <EditorLines rows={(frame.lines ?? []).map((line, i) => ({line: frame.numbers![i], text: line}))}
          firstLine={frame.numbers[0]} allowGaps /> : <pre>{frame.lines?.join("\n")}</pre>}
      </div>}
  </>;
}

// Keep long listings at a readable size. The camera preview follows new pages,
// while the result only moves when the reader clicks a reference or a page button.
export function SourcePreview({ rows, firstLine, photo, pending, readFrames, frameCount, unnumbered, separatePages }: CaptureInfo & {
  rows: readonly EditorRow[]; firstLine?: number; photo?: string; pending?: boolean;
}) {
  const pane = useRef<HTMLDivElement>(null);
  const [original, setOriginal] = useState(false);
  const first = rows[0]?.line;
  const last = rows.at(-1)?.line;
  const previous = useRef({ first, last });
  useLayoutEffect(() => {
    const list = pane.current;
    if (list && first && last) {
      const gap = list.querySelector<HTMLElement>(".captured-editor-gap");
      if (gap) list.scrollTop = gap.offsetTop - list.clientHeight / 3;
      else if (first < (previous.current.first ?? first)) list.scrollTop = 0;
      else if (last !== previous.current.last) list.scrollTop = list.scrollHeight;
    }
    previous.current = { first, last };
  }, [first, last, rows.length, firstLine]);
  const hasFrames = !!readFrames?.length;
  const showPhoto = (original || (!rows.length && !!frameCount)) && !!photo;
  const range = first && last ? unnumbered ? " · 收录序号 " + formatLineRange(first, last) : " · 第 " + formatLineRange(first, last) + " 行" : "";
  if (original && hasFrames) return <section className="read-code" aria-label="收录画面">
    <FrameReader frames={readFrames} onBack={() => setOriginal(false)} backLabel="返回收录" />
  </section>;
  return <section className="read-code" aria-label="代码收录">
    <div className="read-bar">
      <strong>{pending ? "正在联想拼接…" : frameCount ? "已收录 " + frameCount + " 屏" : "原代码"}{range}</strong>
      {hasFrames ? <button type="button" onClick={() => setOriginal(true)}>逐屏查看</button>
        : photo && rows.length > 0 && <button type="button" aria-pressed={showPhoto}
          onClick={() => setOriginal(!original)}>{showPhoto ? "返回收录" : "查看原图"}</button>}
      {!showPhoto && rows.length > 0 && <PageButtons pane={pane} />}
    </div>
    {/* eslint-disable-next-line @next/next/no-img-element -- The photo is a local data URL. */}
    {showPhoto && <img className="read-photo" src={photo} alt="最近收录的代码原图" />}
    <div className="read-listing" hidden={showPhoto} ref={pane}>
      {separatePages && rows.length > 0 && <p className="separate-pages">仅预览已对齐的部分。解析会使用全部 {frameCount} 屏。</p>}
      {rows.length ? <EditorLines rows={rows} firstLine={firstLine ?? first} allowGaps /> :
        <p>{frameCount ? "已保存画面，解析时将结合原图读取。" : "等待收录。文档和截图无需行号，可逐屏加入代码和说明。"}</p>}
    </div>
  </section>;
}

export default function ReadCodeResult({ code, firstLine = 1, analysis }: {
  code: string; firstLine?: number; analysis: CodeAnalysis & CaptureInfo & {
    summary?: string; stitched?: boolean; inferredLines?: readonly number[]; assumptions?: string;
  };
}) {
  const rows = useMemo(() => code.split("\n").map((text, i) => ({ line: firstLine + i, text })), [code, firstLine]);
  const last = rows[rows.length - 1].line;
  const [source, setSource] = useState(false);
  const [photos, setPhotos] = useState(false);
  const inferred = useMemo(() => new Set(analysis.inferredLines), [analysis.inferredLines]);
  const sourceName = analysis.stitched ? "AI 拼接稿" : "原代码";
  const [highlight, setHighlight] = useState<Range>();
  const [copy, setCopy] = useState("");
  const listing = useRef<HTMLDivElement>(null);
  const explanation = useRef<HTMLDivElement>(null);

  useLayoutEffect(() => {
    if (!source || !highlight || !listing.current) return;
    const row = listing.current.querySelector<HTMLElement>('[data-line="' + highlight[0] + '"]');
    if (row) listing.current.scrollTop = row.offsetTop - listing.current.clientHeight / 4;
  }, [source, highlight]);

  async function copySource() {
    try { await navigator.clipboard.writeText(code); setCopy("已复制"); }
    catch { setCopy("请手动复制"); }
  }

  function paragraph(text: string) {
    return text.split(/(第\s*\d+(?:\s*[-–—~～至到]\s*第?\s*\d+)?\s*行)/gu).map((part, i) => {
      if (!(i % 2)) return part;
      const [start, end = start] = (part.match(/\d+/g) ?? []).map(Number);
      if (start < firstLine || end < start || end > last) return part;
      return <button key={i} type="button" className="read-ref" title={"查看" + sourceName + part}
        onClick={() => { setHighlight([start, end]); setSource(true); }}>{part}</button>;
    });
  }

  return <section className="read-code" aria-label="代码解析">
    {photos && analysis.readFrames?.length ? <FrameReader frames={analysis.readFrames} onBack={() => setPhotos(false)}
      backLabel={source ? "返回拼接稿" : "返回解析"} /> : <div className="read-bar">
      <strong>{source ? <CodeXml size={17} /> : <MessageSquareText size={17} />}
        {source ? sourceName : "代码解析"}{analysis.stitched && analysis.frameCount ? " · " + analysis.frameCount + " 屏" : ""}
        {analysis.stitched ? " · 稿件第 " : analysis.unnumbered ? " · 收录序号第 " : " · 第 "}{formatLineRange(firstLine, last)} 行
      </strong>
      {!!analysis.readFrames?.length && <button type="button" onClick={() => setPhotos(true)}>查看原屏</button>}
      {source && <button type="button" onClick={copySource}><Copy size={15} />{copy || (analysis.stitched ? "复制拼接稿" : "复制原代码")}</button>}
      <button type="button" className="read-toggle" onClick={() => setSource(!source)}>
        {source ? <><ArrowLeft size={16} />返回解析</> : <><CodeXml size={17} />{analysis.stitched ? "查看拼接稿" : "查看原代码"}</>}
      </button>
      <PageButtons pane={source ? listing : explanation} />
    </div>}
    <div className="read-notes" hidden={source || photos} ref={explanation}>
      <article>
        {analysis.title && <h2>{analysis.title}</h2>}
        {analysis.summary && <p className="read-summary">{paragraph(analysis.summary)}</p>}
        {analysis.stitched && <aside className="read-inference">
          <strong>{inferred.size ? `AI 推测 · ${inferred.size} 行` : "AI 拼接稿"}</strong>
          {inferred.size > 0 && <div className="inferred-links">
            {[...inferred].slice(0, 8).map(n => <span key={n}>{paragraph("第 " + n + " 行")}</span>)}
            {inferred.size > 8 && <span>其余见拼接稿标记</span>}
          </div>}
          <div>{analysis.assumptions ? paragraph(analysis.assumptions) : "文中行号对应 AI 拼接稿，可对照实拍画面核对。"}</div>
        </aside>}
        <h3>代码逻辑</h3>
        {analysis.approach?.trim().split(/\n+/).map((text, index) => <p key={index}>{paragraph(text)}</p>)}
        {analysis.complexity && <><h3>时间与空间复杂度</h3><p>{paragraph(analysis.complexity)}</p></>}
      </article>
    </div>
    <div className="read-listing" hidden={!source || photos} ref={listing}>
      <EditorLines rows={rows} firstLine={firstLine} highlight={highlight} inferred={inferred} />
    </div>
  </section>;
}
