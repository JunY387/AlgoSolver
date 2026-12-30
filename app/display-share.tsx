"use client";

import { useEffect, useEffectEvent, useRef, useState } from "react";
import type { RefObject } from "react";
import { Monitor, X } from "lucide-react";
import { DisplayConnectionError, observeDisplay, requestDisplay } from "./display-connection";
import type { CaptureRequest, DisplayRoom, DisplayScanStatus, DisplaySnapshot } from "./display-snapshot";
import type { ScanEntry } from "./scan-session";

function displaySnapshot(entry: ScanEntry, includePhotos: boolean): DisplaySnapshot {
  const { answer, problem } = entry;
  return {
    readingCode: entry.readingCode, firstLine: entry.phase === "solved" ? answer?.firstLine ?? entry.firstLine : entry.firstLine,
    unnumbered: entry.unnumbered, frameCount: entry.frameCount, separatePages: entry.separatePages,
    stitched: answer?.stitched, inferredLines: answer?.inferredLines, assumptions: answer?.assumptions?.slice(0, 8000),
    sourceRows: entry.readingCode && entry.phase !== "solved" ? entry.editorCollection?.rows : undefined,
    historyId: entry.historyId, savedAt: entry.savedAt, historyVersion: entry.historyVersion,
    number: problem.number, title: problem.title, kind: problem.kind, phase: entry.phase,
    summary: (answer?.summary ?? problem.summary).slice(0, 8000),
    statement: entry.statementTranscript.slice(0, 24_000),
    statementPhoto: includePhotos ? entry.statementPhoto : undefined,
    editorPhoto: includePhotos && entry.phase !== "solved" ? entry.editorPhoto : undefined,
    code: answer?.code ?? "", approach: answer?.approach.slice(0, 24_000) ?? "",
    complexity: answer?.complexity.slice(0, 4000) ?? "",
    message: entry.phase === "solved" && answer?.code && !entry.readingCode ? answer.message?.slice(0, 1200) || undefined : undefined,
    options: answer?.options ?? problem.options, selectedOptions: answer?.selectedOptions ?? [],
    error: entry.error?.slice(0, 1200), editorRows: entry.readingCode || entry.phase === "solved" ? undefined : entry.editorCollection?.rows,
  };
}

export function useDisplayShare(currentEntry: ScanEntry | undefined, scanStatus: DisplayScanStatus,
  onResume: (holdId: string) => void, onCapture: (request: CaptureRequest) => void, entries: readonly ScanEntry[]) {
  const resume = useEffectEvent(onResume);
  const capture = useEffectEvent(onCapture);
  const [room, setRoom] = useState<DisplayRoom | null>(null);
  const [paired, setPaired] = useState(false);
  const [expiredCode, setExpiredCode] = useState(false);
  const [busy, setBusy] = useState(false);
  const [setupError, setSetupError] = useState("");
  const [syncError, setSyncError] = useState("");
  const revision = useRef(0);
  const transitions = useRef<{
    token: string;
    activeId?: string;
    pending: { revision: number; snapshot: DisplaySnapshot }[];
    flushing?: Promise<void>;
  } | null>(null);
  const snapshotText = JSON.stringify({ snapshot: currentEntry ? displaySnapshot(currentEntry, paired) : null, scanStatus });
  const finalizedSnapshot = useEffectEvent((id: string) => {
    const entry = entries.find(item => item.historyId === id);
    if (!entry) return;
    const snapshot = displaySnapshot(entry, paired);
    // The archive keeps the statement photo and omits transient editor previews.
    delete snapshot.editorPhoto;
    delete snapshot.editorRows;
    return snapshot;
  });

  async function changeRoom(create: boolean) {
    if (busy) return;
    setBusy(true);
    setSetupError("");
    try {
      if (room) await requestDisplay("DELETE", { token: room.token });
      setRoom(null);
      setPaired(false);
      setExpiredCode(false);
      setSyncError("");
      if (create) {
        const created = await requestDisplay<DisplayRoom>("POST", { body: { action: "create" } });
        revision.current = 0;
        setRoom(created);
      }
    } catch (error) {
      setSetupError(error instanceof Error ? error.message : "无法更新展示连接。");
    } finally {
      setBusy(false);
    }
  }

  useEffect(() => {
    if (!room || expiredCode) return;
    return observeDisplay(room.token, state => {
      setPaired(state.paired);
      if (state.resumeRequest) resume(state.resumeRequest);
      if (state.captureRequest) capture(state.captureRequest);
      if (!state.paired && Date.now() >= room.codeExpiresAt) setExpiredCode(true);
    }, error => {
      if (error instanceof DisplayConnectionError && error.status === 410) {
        setRoom(null);
        setPaired(false);
        return false;
      }
      return true;
    }, paired ? 650 : 950);
  }, [room, paired, expiredCode]);

  useEffect(() => {
    if (!room) {
      transitions.current = null;
      return;
    }
    const controller = new AbortController();
    const content = JSON.parse(snapshotText) as { snapshot: DisplaySnapshot | null; scanStatus: DisplayScanStatus };
    if (transitions.current?.token !== room.token) transitions.current = { token: room.token, pending: [] };
    const stream = transitions.current;
    if (stream.activeId && stream.activeId !== content.snapshot?.historyId) {
      const snapshot = finalizedSnapshot(stream.activeId);
      if (snapshot) stream.pending.push({ revision: ++revision.current, snapshot });
    }
    stream.activeId = content.snapshot?.historyId;
    const update = { revision: ++revision.current, ...content };
    let timer: number | undefined;

    async function send(token: string) {
      try {
        // Only live previews are superseded. A new render waits for the same
        // archive writes, in revision order, before publishing the current view.
        if (stream.pending.length) {
          stream.flushing ??= (async () => {
            while (stream.pending.length) {
              await requestDisplay("PUT", { token, body: stream.pending[0] });
              stream.pending.shift();
            }
          })().finally(() => { stream.flushing = undefined; });
          await stream.flushing;
        }
        if (controller.signal.aborted) return;
        await requestDisplay("PUT", { token, body: { ...update, scannerNow: Date.now() }, signal: controller.signal });
        if (!controller.signal.aborted) setSyncError("");
      } catch (error) {
        if (controller.signal.aborted) return;
        setSyncError(error instanceof Error ? error.message : "题目暂时无法同步。");
        if (error instanceof DisplayConnectionError && error.status === 410) {
          setRoom(null);
          setPaired(false);
          setSetupError(error.message);
        } else if (!(error instanceof DisplayConnectionError) || error.status >= 500) {
          timer = window.setTimeout(() => void send(token), 2_000);
        }
      }
    }

    void send(room.token);
    return () => {
      controller.abort();
      window.clearTimeout(timer);
    };
  }, [room, snapshotText]);

  return { room, paired, expiredCode, busy, setupError, syncError, changeRoom };
}

export function ShareDisplayDialog({ dialogRef, share }: {
  dialogRef: RefObject<HTMLDialogElement | null>;
  share: ReturnType<typeof useDisplayShare>;
}) {
  const { room, paired, expiredCode, busy, setupError, syncError, changeRoom } = share;

  return (
    <dialog ref={dialogRef} className="key-dialog" aria-labelledby="share-display-title">
      <div className="dialog-head">
        <h2 id="share-display-title"><Monitor size={21} />连接展示屏</h2>
        <button type="button" className="icon-button" aria-label="关闭展示设置" onClick={() => dialogRef.current?.close()}><X size={21} /></button>
      </div>
      <p>在另一台设备打开本站，选择「接收答案」，输入这里的配对码。</p>
      {room && (paired ? <p className="message notice" role="status">展示屏已连接。</p>
        : expiredCode ? <p className="message notice" role="status">配对码已过期。</p>
        : <div className="display-pair-code" role="status">
          <strong aria-label={"配对码 " + room.code}>{room.code}</strong>
          <span>五分钟内有效，只能使用一次</span>
        </div>)}
      {setupError && <p className="message error" role="alert">{setupError}</p>}
      {room && syncError && <p className="message error" role="alert">{syncError}</p>}
      <div className="dialog-actions">
        {room && <button type="button" className="button secondary" disabled={busy}
          onClick={() => void changeRoom(false)}>断开连接</button>}
        {room && !expiredCode
          ? <button type="button" className="button primary" onClick={() => dialogRef.current?.close()}>完成</button>
          : <button type="button" className="button primary" disabled={busy}
            onClick={() => void changeRoom(true)}>{busy ? "正在生成…" : "生成配对码"}</button>}
      </div>
    </dialog>
  );
}
