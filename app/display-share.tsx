"use client";

import { useEffect, useEffectEvent, useRef, useState } from "react";
import type { RefObject } from "react";
import { Monitor, X } from "lucide-react";
import { DisplayConnectionError, observeDisplay, requestDisplay } from "./display-connection";
import type { CaptureRequest, DisplayRoom, DisplayScanStatus, DisplaySnapshot } from "./display-snapshot";

export function useDisplayShare(snapshot: DisplaySnapshot | null, scanStatus: DisplayScanStatus,
  onResume: (holdId: string) => void, onCapture: (request: CaptureRequest) => void) {
  const resume = useEffectEvent(onResume);
  const capture = useEffectEvent(onCapture);
  const [room, setRoom] = useState<DisplayRoom | null>(null);
  const [paired, setPaired] = useState(false);
  const [expiredCode, setExpiredCode] = useState(false);
  const [busy, setBusy] = useState(false);
  const [setupError, setSetupError] = useState("");
  const [syncError, setSyncError] = useState("");
  const revision = useRef(0);
  const visibleSnapshot = snapshot && !paired ? { ...snapshot, statementPhoto: undefined, editorPhoto: undefined } : snapshot;
  const snapshotText = JSON.stringify({ snapshot: visibleSnapshot, scanStatus });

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
    }, paired ? 1_800 : 950);
  }, [room, paired, expiredCode]);

  useEffect(() => {
    if (!room) return;
    const controller = new AbortController();
    const content = JSON.parse(snapshotText) as { snapshot: DisplaySnapshot | null; scanStatus: DisplayScanStatus };
    const update = { revision: ++revision.current, ...content };
    let timer: number | undefined;

    async function send(token: string) {
      try {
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
