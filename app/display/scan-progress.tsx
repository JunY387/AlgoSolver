"use client";

import { useEffect, useState } from "react";
import type { DisplayScanStatus } from "../display-snapshot";

export default function ScanProgress({ status, clockOffset, choice, actionError, answerError, notice }: {
  status: DisplayScanStatus;
  clockOffset: number;
  choice: boolean;
  actionError?: string;
  answerError?: string;
  notice?: string;
}) {
  const { collection } = status;
  const editor = status.collectionTarget === "editor";
  const [now, setNow] = useState(0);
  const deadline = collection?.retryAt;
  useEffect(() => {
    if (deadline == null) return;
    const tick = () => setNow(Date.now());
    tick();
    const timer = window.setInterval(tick, 250);
    return () => window.clearInterval(timer);
  }, [deadline]);

  const remaining = (at: number) => Math.max(0, Math.ceil((at - now - clockOffset) / 1_000));
  return (
    <section className="display-scan-progress" aria-label="扫描进度">
      <strong role="status">{status.message}</strong>
      {collection && (
        collection.stage === "recording" ? <p>正在收录本屏。</p> : <>
          {now > 0 && collection.retryAt !== null && remaining(collection.retryAt) > 0 && (
            <p role="timer">自动重新扫描还有 {remaining(collection.retryAt)} 秒</p>
          )}
          <p>{choice ? "题干和选项收全后，点「开始解题」。"
            : editor ? "收录完成后点击「开始解题」。" : "题面收全后，点「结束题面扫描」开始收录编辑器。"}</p>
          {status.missing.length > 0 && <p>待补充 {status.missing.join("、")}</p>}
        </>
      )}
      {editor && !collection && <p>可在右侧编辑器内下滑，按画面行号收录。</p>}
      {notice && <p role="status">{notice}</p>}
      {actionError && <p role="alert">{actionError}</p>}
      {answerError && <p role="alert">{answerError}</p>}
    </section>
  );
}
