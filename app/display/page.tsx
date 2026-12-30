"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import type { FormEvent } from "react";
import { Monitor, ScanLine } from "lucide-react";
import CaptureControls from "../capture-controls";
import PairingKeypad from "./pairing-keypad";
import CapturePanes from "../capture-panes";
import HistoryDialog, { HistoryButton } from "../history-dialog";
import { finalizeStatementTranscript, withoutEditorTemplate } from "../question-collection";
import ScanProgress from "./scan-progress";
import { DisplayConnectionError, observeViewerDisplay, requestDisplay } from "../display-connection";
import type { CaptureClick, CaptureRequest, DisplayScanStatus, DisplaySnapshot } from "../display-snapshot";

const storageKey = "algorithm-display-pairing";

function remember(token: string) {
  try {
    if (token) sessionStorage.setItem(storageKey, token);
    else sessionStorage.removeItem(storageKey);
  } catch { /* Pairing still works in the current page without storage. */ }
}

const phaseLabel = { collecting: "正在收集题面", solving: "正在解题", solved: "已解答", failed: "解题未完成" };


export default function DisplayPage() {
  const archiveDialog = useRef<HTMLDialogElement>(null);
  const [token, setToken] = useState("");
  const [code, setCode] = useState("");
  const [snapshot, setSnapshot] = useState<DisplaySnapshot | null>(null);
  const [scanStatus, setScanStatus] = useState<DisplayScanStatus>();
  const [clockOffset, setClockOffset] = useState(0);
  const [connected, setConnected] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [copyMessage, setCopyMessage] = useState("");
  const [submittedAction, setSubmittedAction] = useState<{ id: string; error?: string }>();
  const [queuedAction, setQueuedAction] = useState<CaptureRequest["action"]>();

  useEffect(() => {
    try { setToken(sessionStorage.getItem(storageKey) ?? ""); }
    catch { /* The current page can still pair without storage. */ }
  }, []);

  useEffect(() => {
    if (!token) return;
    return observeViewerDisplay(token, state => {
      setConnected(true);
      setError("");
      setSnapshot(state.snapshot);
      setScanStatus(state.scanStatus);
      setQueuedAction(state.captureRequest?.action);
      const now = Date.now();
      setClockOffset((state.serverNow ?? now) - now + (state.scannerClockOffset ?? 0));
    }, problem => {
      setConnected(false);
      if (problem instanceof DisplayConnectionError && (problem.status === 410 || problem.status === 401)) {
        remember("");
        setToken("");
        setCode("");
        setSnapshot(null);
        setScanStatus(undefined);
        setQueuedAction(undefined);
        setError(problem.message);
        return false;
      }
      setError("连接暂时中断，正在重试…");
      return true;
    });
  }, [token]);

  useEffect(() => { setCopyMessage(""); }, [snapshot?.code]);

  async function join(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || !/^\d{6}$/.test(code)) return;
    setBusy(true);
    setError("");
    try {
      const joined = await requestDisplay<{ token: string }>("POST", { body: { action: "join", code } });
      remember(joined.token);
      setToken(joined.token);
    } catch (problem) {
      setError(problem instanceof Error ? problem.message : "配对失败，请重试。");
    } finally {
      setBusy(false);
    }
  }

  async function submitAction(intent: "capture" | "advance" | "next" | "append" | CaptureClick) {
    if (!connected || (intent === "next" ? nextPending : actionPending)) return;
    const control = scanStatus?.captureControl;
    const hold = scanStatus?.hold;
    let body: CaptureRequest | { action: "resume"; holdId: string };
    if (intent === "append") {
      if (!hold || !snapshot?.readingCode || snapshot.phase !== "solved") return;
      body = { action: "append_code", id: hold.id };
    } else if (intent === "next" && nextId) {
      body = { action: "next_question", id: nextId };
    } else if (intent === "next" && hold) {
      body = { action: "resume", holdId: hold.id };
    } else if (intent !== "next" && intent !== "advance" && intent !== "capture" && control?.scanId) {
      body = { action: intent, id: control.id, scanId: control.scanId };
    } else if (intent === "capture" && control?.scanId) {
      body = { action: control.target === "statement" ? "scan_statement" : "scan_editor", id: control.id, scanId: control.scanId };
    } else if (intent === "advance" && control && control.canAdvance !== false) {
      body = { action: control.target === "statement" ? "finish_statement" : "solve_editor", id: control.id };
    } else return;

    const id = "scanId" in body ? body.scanId : "holdId" in body ? body.holdId : body.id;
    setSubmittedAction({ id });
    try {
      await requestDisplay("PATCH", { token, body });
    } catch (problem) {
      setSubmittedAction(current => current?.id === id ? { id,
        error: problem instanceof Error ? problem.message : "暂时无法执行扫描操作，请重试。" } : current);
    }
  }

  async function leave() {
    try { await requestDisplay("DELETE", { token }); }
    catch { /* The scanner can also end the pairing directly. */ }
    remember("");
    setToken("");
    setCode("");
    setSubmittedAction(undefined);
    setQueuedAction(undefined);
    setConnected(false);
    setSnapshot(null);
    setScanStatus(undefined);
    setError("");
  }

  const capture = scanStatus?.captureControl;
  const mouseControls = capture?.autoContinue !== undefined;
  const actionId = scanStatus?.captureControl?.id;
  const manualId = scanStatus?.captureControl?.scanId;
  const nextId = scanStatus?.nextQuestionId === snapshot?.historyId ? scanStatus?.nextQuestionId : undefined;
  const nextActionId = nextId ?? scanStatus?.hold?.id;
  const currentAction = submittedAction && (submittedAction.id === actionId || submittedAction.id === manualId || submittedAction.id === nextActionId || submittedAction.id === scanStatus?.hold?.id)
    ? submittedAction : undefined;
  const actionPending = !!queuedAction || (!!currentAction && !currentAction.error);
  const nextPending = queuedAction === "next_question" || (!!currentAction && currentAction.id === nextActionId && !currentAction.error);
  const collectionTarget = scanStatus?.captureControl?.target ?? scanStatus?.collectionTarget ??
    (snapshot?.phase === "collecting" && (!scanStatus || scanStatus.collection) ? "statement" : undefined);
  const stage = snapshot?.phase === "collecting" ? collectionTarget === "editor" ? "editor" : "statement"
    : snapshot?.phase ?? "statement";
  const legacyEditor = snapshot?.editorPreview ?? snapshot?.editor?.template;
  const legacyCode = snapshot?.editorRows === undefined ? legacyEditor : undefined;
  const rawStatement = snapshot?.statement ?? "";
  const legacyTemplate = !snapshot?.statementPhoto && !snapshot?.editorPhoto && snapshot?.editorRows === undefined ? legacyEditor : undefined;
  const statement = useMemo(() => finalizeStatementTranscript(
    legacyTemplate ? withoutEditorTemplate(rawStatement, legacyTemplate) : rawStatement
  ), [rawStatement, legacyTemplate]);
  const readingCode = !!(snapshot?.readingCode || capture?.readingCode || scanStatus?.readingCode);
  const editorHasRows = !!(snapshot?.frameCount || snapshot?.sourceRows?.length || snapshot?.editorRows?.length || legacyCode?.trim());
  const failed = snapshot?.phase === "failed";
  const choice = !!snapshot && snapshot.kind !== "algorithm";
  const actionLabel = readingCode || scanStatus?.hold || scanStatus?.captureControl?.canAdvance === false ? undefined
    : failed && collectionTarget ? "重新解题"
    : collectionTarget === "statement" ? choice ? "开始解题" : "结束题面扫描"
    : collectionTarget === "editor" ? editorHasRows ? "开始解题" : "按题面解题" : undefined;
  const manualLabel = !readingCode && !scanStatus?.hold && collectionTarget && (failed
    ? collectionTarget === "editor" && snapshot?.kind === "algorithm" ? "补录编辑器" : undefined
    : collectionTarget === "statement" ? "手动扫描题面" : "手动扫描编辑器");
  const legacyUnavailable = !mouseControls && ((actionLabel && !actionId) || (manualLabel && !manualId));
  const actionNotice = actionPending && !currentAction?.error && !capture?.busy ? "操作已发送，等待扫描端响应…"
    : scanStatus?.captureBlocked ? "请先在扫描端更新 API 密钥。"
    : connected && legacyUnavailable ? "请刷新扫描端并重新配对，以启用顶部按钮。" : undefined;
  const codeAnswer = snapshot?.code;
  const answerError = snapshot?.phase === "failed" ? snapshot.error || phaseLabel.failed : undefined;

  async function copyCode() {
    if (!codeAnswer) return;
    try {
      await navigator.clipboard.writeText(codeAnswer);
      setCopyMessage("已复制");
    } catch {
      setCopyMessage("请手动复制");
    }
  }

  return (
    <div className="display-shell">
      <header className="topbar">
        <div className="topbar-inner">
          <a className="brand" href="/algo-solver" aria-label="算法题助手首页">
            <span className="brand-icon"><ScanLine size={21} /></span><span>算法题助手</span>
          </a>
          <div className="display-toolbar-actions">
            <HistoryButton onClick={() => archiveDialog.current?.showModal()} />
            {token && <>
              {mouseControls && capture && <CaptureControls control={capture} choice={choice}
                editorHasRows={editorHasRows} failed={failed} disabled={!connected || actionPending}
                onClick={action => void submitAction(action)} />}
              {!mouseControls && manualLabel && (
                <button type="button" className="button secondary compact" onClick={() => void submitAction("capture")}
                  disabled={!connected || !manualId || actionPending} aria-busy={actionPending}>
                  {manualLabel}
                </button>
              )}
              {!mouseControls && actionLabel && (
                <button type="button" className="button primary compact" onClick={() => void submitAction("advance")}
                  disabled={!connected || !actionId || actionPending} aria-busy={actionPending}>
                  {actionLabel}
                </button>
              )}
              {snapshot?.readingCode && scanStatus?.hold && <button type="button" className="button primary compact"
                onClick={() => void submitAction("append")} disabled={!connected || actionPending}>继续加录</button>}
              {(nextActionId || mouseControls) && (
                <button type="button" className="button secondary compact switch-question" onClick={() => void submitAction("next")}
                  disabled={!connected || !nextActionId || nextPending} aria-busy={nextPending}>下一题</button>
              )}
              <button type="button" className="button secondary compact" onClick={() => void leave()}>退出展示</button>
            </>}
          </div>
        </div>
      </header>
      <main className="display-view">
        {!token ? (
          <section className="panel display-join" aria-labelledby="display-join-title">
            <div className="panel-head"><h1 id="display-join-title"><Monitor size={22} />接收答案</h1></div>
            <p>输入扫描设备上显示的六位配对码。</p>
            <form onSubmit={join}>
              <label htmlFor="display-code">配对码</label>
              <input id="display-code" name="code" inputMode="numeric" autoComplete="off" value={code}
                onChange={event => setCode(event.target.value.replace(/\D/g, "").slice(0, 6))}
                pattern="[0-9]{6}" required />
              <PairingKeypad code={code} onChange={setCode} disabled={busy} />
              <button type="submit" className="button primary" disabled={busy || code.length !== 6}>
                {busy ? "正在连接…" : "连接扫描设备"}
              </button>
            </form>
            {error && <p className="message error" role="alert">{error}</p>}
          </section>
        ) : (
          <section className="panel display-session" aria-label="同步解答">
            <p className="display-live-status" role="status" data-connected={connected || undefined}>
              {error || (connected ? "已连接扫描设备" : "正在连接扫描设备…")}
            </p>
            {scanStatus ? <ScanProgress status={scanStatus} clockOffset={clockOffset} choice={choice}
              actionError={currentAction?.error} answerError={answerError} notice={actionNotice} />
              : <div className="display-scan-progress" role="status">
                {actionNotice || (snapshot ? phaseLabel[snapshot.phase] : "等待开始扫描。")}
                {answerError && <p role="alert">{answerError}</p>}
              </div>}
            <CapturePanes key={snapshot?.historyId ?? snapshot?.title}
              stage={stage} title={snapshot?.title} statement={statement} statementPhoto={snapshot?.statementPhoto}
              readingCode={readingCode} firstLine={snapshot?.firstLine} frameCount={snapshot?.frameCount}
              unnumbered={snapshot?.unnumbered} separatePages={snapshot?.separatePages}
              editorPhoto={snapshot?.editorPhoto} rows={snapshot?.sourceRows ?? snapshot?.editorRows} legacyCode={legacyCode}
              collectingEditor={collectionTarget === "editor" && snapshot?.phase === "collecting"}
              choice={choice} analysis={snapshot ?? undefined}
              answer={snapshot?.phase === "solved" ? snapshot.kind === "algorithm" ? snapshot.code : snapshot.selectedOptions.join("、") : undefined}
              onCopy={() => void copyCode()} copyMessage={copyMessage} />
          </section>
        )}
      </main>
      <HistoryDialog dialogRef={archiveDialog} />
    </div>
  );
}
