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
  const { collection, captureControl } = status;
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
          <p>{choice ? "收齐题目和选项后点「开始解题」。"
            : captureControl?.imagesOnly ? "从收录端选择下一张代码或说明图片。"
            : status.readingCode ? "手动加录会保留整屏。解析时将结合所有画面推断缺失内容。"
            : editor ? "保持行号和代码同时入镜，翻页时留两三行重叠。"
            : "翻页时保留一段重叠文字。扫本题只追加，换题请点「下一题」。"}</p>
          {status.missing.length > 0 && <p>待补充 {status.missing.join("、")}</p>}
        </>
      )}
      {captureControl?.editorGap && status.message !== captureControl.editorGap &&
        <p role="alert">{captureControl.editorGap}</p>}
      {notice && <p role="status">{notice}</p>}
      {actionError && <p role="alert">{actionError}</p>}
      {answerError && <p role="alert">{answerError}</p>}
    </section>
  );
}
