"use client";

import { useEffect, useEffectEvent, useLayoutEffect, useRef, useState } from "react";
import { Braces, Camera, ChevronRight, KeyRound, ScanLine, Undo2 } from "lucide-react";
import GuidedCode from "../../guided-code";
import { type ScanEntry, useScanSession } from "../../scan-session";
import { attachFeed } from "./feed";
import { solverSession, type Target } from "./session";
import s from "./panel.module.css";

const keyPattern = /^sk-[\w-]{8,512}$/;
const ignoreVoice = () => {};
const noVoicePlaying = () => false;

type Props = { active: boolean; paired: boolean; stream: MediaStream | null };

export function SolverPanel({ active, paired, stream }: Props) {
  const scan = useScanSession(ignoreVoice, noVoicePlaying);
  const solver = solverSession(scan);
  const { current, control } = solver;
  const { running, message, entries, detectBusy, pending, autoPaused } = scan.snapshot;
  const video = useRef<HTMLVideoElement>(null);
  const feed = useRef<ReturnType<typeof attachFeed> | null>(null);
  const [ready, setReady] = useState(false);
  const [capturing, setCapturing] = useState(false);
  const [automatic, setAutomatic] = useState(false);
  const [editing, setEditing] = useState(false);
  const [temporary, setTemporary] = useState(false);
  const [error, setError] = useState("");
  const showKey = !running || autoPaused || editing;
  const busy = capturing || detectBusy || !!pending;
  const canCapture = active && !!stream && ready && !showKey && !!control && !busy;
  const continuing = automatic && solver.canAuto;

  const initialize = useEffectEvent(() => {
    if (scan.snapshot.running) return;
    try {
      const key = localStorage.getItem("algorithm-camera-openai-key");
      if (key && keyPattern.test(key)) scan.start(key);
    } catch { /* Storage may be unavailable. Offer a session-only key below. */ }
  });
  useEffect(() => { if (active) initialize(); }, [active]);

  const suspend = useEffectEvent(() => {
    scan.pauseDetection();
    setAutomatic(false);
    setReady(false);
    setCapturing(false);
    setError("");
  });
  useLayoutEffect(() => {
    if (!active || !stream || !video.current) return;
    const source = attachFeed(video.current, stream);
    feed.current = source;
    return () => {
      feed.current = null;
      source.detach();
      suspend();
    };
  }, [active, stream]);

  async function capture(target?: Target) {
    const source = feed.current;
    if (!canCapture || !source || source.busy || (!target && !continuing)) return;
    try {
      const submitted = source.take(solver, target);
      if (source.busy) {
        setError("");
        setCapturing(true);
      }
      await submitted;
    } catch (err) {
      if (feed.current !== source) return;
      setAutomatic(false);
      setError(err instanceof Error ? err.message : "无法读取画面，请重试。");
    } finally {
      if (feed.current === source) setCapturing(false);
    }
  }

  const poll = useEffectEvent(() => { void capture(); });
  useEffect(() => {
    if (!continuing || !canCapture) return;
    const timer = window.setInterval(poll, 300);
    return () => window.clearInterval(timer);
  }, [continuing, canCapture]);

  function stopAutomatic() {
    setAutomatic(false);
    setError("");
  }

  return (
    <div className={s.panel}>
      <section className={s.capture} aria-label="收录画面">
        <div className={s.header}>
          <h2><Camera size={18} />收录画面</h2>
          {running && !autoPaused && <button type="button" disabled={busy} onClick={() => {
            stopAutomatic();
            setEditing(!editing);
          }}>
            <KeyRound size={14} />{editing ? "取消更换" : temporary ? "临时密钥" : "已用本机密钥"}
          </button>}
        </div>
        <div className={s.preview}>
          <video ref={video} autoPlay playsInline muted aria-label="收录端摄像头预览"
            onPlaying={() => setReady(!!feed.current)} onEnded={() => setReady(false)} />
          {!ready && <span>{paired ? "等待收录端画面…" : "请先连接收录端"}</span>}
        </div>
        {showKey && active && <form className={s.form} onSubmit={e => {
          e.preventDefault();
          const form = e.currentTarget;
          const key = String(new FormData(form).get("openai-key") ?? "").trim();
          if (!keyPattern.test(key)) {
            setError("请输入以 sk- 开头的 OpenAI API 密钥。");
            return;
          }
          if (running) scan.replaceKey(key);
          else scan.start(key);
          form.reset();
          setTemporary(true);
          setEditing(false);
          stopAutomatic();
        }}>
          <label htmlFor="relay-solver-key">OpenAI API 密钥 · 仅本次使用</label>
          <input id="relay-solver-key" name="openai-key" type="password" maxLength={515}
            required autoComplete="off" autoCapitalize="none" spellCheck={false} placeholder="sk-…" />
          <button type="submit" className={s.primary}>使用密钥</button>
        </form>}
        <div className={s.actions}>
          {solver.canStatement && <button type="button" className={s.primary} disabled={!canCapture}
            onClick={() => void capture("statement")}><ScanLine size={17} />扫本题</button>}
          {solver.beginEditor && <button type="button" disabled={!canCapture} onClick={() => {
            stopAutomatic();
            solver.beginEditor?.();
          }}>切到编辑器</button>}
          {solver.canEditor && <button type="button" disabled={!canCapture}
            onClick={() => void capture("editor")}><Braces size={17} />扫编辑器</button>}
          {current?.phase === "collecting" && <button type="button" aria-pressed={continuing}
            disabled={!canCapture} onClick={() => {
              if (!continuing) solver.enableAuto();
              setAutomatic(!continuing);
            }}>自动续扫{continuing ? "已开" : "已关"}</button>}
          {solver.undo && <button type="button" disabled={busy || showKey} onClick={() => {
            stopAutomatic();
            solver.undo?.();
          }}><Undo2 size={15} />撤销上一屏</button>}
        </div>
        <p role="status" className={s.message}>{running ? control?.editorGap || message :
          "在展示端设置密钥，拍摄题面或带行号的代码。"}</p>
        {error && <p role="alert" className={s.error}>{error}</p>}
        <p className={s.note}>扫描的画面会发给 OpenAI，按 API 用量计费。题面与答案保存在本机 Algo Solver 历史中。密钥不会发给收录端。</p>
      </section>

      <section className={s.result} aria-label="题目和解答">
        <div className={s.header}>
          <h2>题目与解答</h2>
          {current && <div className={s.actions}>
            {current.phase !== "solved" && <button type="button" className={s.primary}
              disabled={busy || showKey || (current.phase !== "failed" && !control?.canAdvance)} onClick={() => {
                stopAutomatic();
                solver.solve();
              }}>{pending ? "解题中…" : current.phase === "failed" ? "重新解题" : "开始解题"}</button>}
            <button type="button" disabled={busy} onClick={() => {
              stopAutomatic();
              scan.nextQuestion(current.historyId);
            }}>下一题<ChevronRight size={15} /></button>
          </div>}
        </div>
        {current ? <Question key={current.id} entry={current} /> : <div className={s.empty}>
          <ScanLine size={32} />
          <strong>对准题目，点击「扫本题」</strong>
          <span>长题可分屏补拍，或在首屏收录后开启自动续扫。确认内容完整后，点击「开始解题」。</span>
        </div>}
        {entries.filter(item => item !== current).reverse().map(item => (
          <details className={s.previous} key={item.id}>
            <summary>{item.problem.title || "之前的题目"}</summary>
            <Question entry={item} />
          </details>
        ))}
      </section>
    </div>
  );
}

function Question({ entry }: { entry: ScanEntry }) {
  const { problem, answer, editorCollection, statementTranscript } = entry;
  const [copied, setCopied] = useState("");
  return (
    <article className={s.question}>
      <h3>{problem.title}</h3>
      {entry.error && <p role="alert" className={s.error}>{entry.error}</p>}
      <details key={answer ? "solved" : "collecting"} open={!answer}>
        <summary>已收录题面{editorCollection?.frames ? "与代码" : ""}</summary>
        <p>{statementTranscript}</p>
        {!!problem.options.length && <ul>{problem.options.map(option =>
          <li key={option.label}>{option.label}. {option.text}</li>)}</ul>}
        {!!editorCollection?.rows.length && <pre>{editorCollection.rows.map(row => row.line + "  " + row.text).join("\n")}</pre>}
      </details>
      {answer && <>
        {!!answer.selectedOptions?.length && <strong>参考选项 {answer.selectedOptions.join("、")}</strong>}
        {answer.code && <>
          <div className={s.header}>
            <strong>Python</strong>
            <button type="button" onClick={async () => {
              try {
                await navigator.clipboard.writeText(answer.code);
                setCopied("已复制");
              } catch { setCopied("请手动复制"); }
            }}>{copied || "复制代码"}</button>
          </div>
          <pre data-code-theme="dark" tabIndex={0}><GuidedCode text={answer.code} highlight /></pre>
        </>}
        {(answer.approach || answer.summary) && <p>{answer.approach || answer.summary}</p>}
        {answer.complexity && <p>{answer.complexity}</p>}
      </>}
    </article>
  );
}
