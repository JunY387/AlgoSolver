export const collectionStages = ["waiting", "recording", "recorded", "rescanning", "rescanned", "rescan_failed"] as const;
export type CollectionStage = (typeof collectionStages)[number];

export type CollectionProgress = {
  stage: CollectionStage;
  frames: number;
  retryAt: number | null;
};

export function startCollectionWindow(frames: number, now: number): CollectionProgress {
  return { stage: frames <= 1 ? "waiting" : "recorded", frames, retryAt: now + 15_000 };
}

export const answerHoldMs = 20 * 60_000;

export type AnswerHold = { id: string; resumeAt: number };

export function recordCollectionFrame(progress: CollectionProgress): CollectionProgress {
  return { ...progress, stage: "recording", retryAt: null };
}

export function restoreCollectionWindow(progress: CollectionProgress, pausedMs: number): CollectionProgress {
  return {
    ...progress,
    retryAt: progress.retryAt === null ? null : progress.retryAt + pausedMs,
  };
}

export function dueCollectionRetry(progress: CollectionProgress, now: number) {
  return progress.retryAt !== null && now >= progress.retryAt ? progress.retryAt : null;
}

export function collectionMessage(progress: CollectionProgress, target: "statement" | "editor" = "statement"): string {
  if (target === "editor") {
    switch (progress.stage) {
      case "waiting":
      case "recorded": return progress.frames
        ? `已收录编辑器 ${progress.frames} 屏。可继续在编辑器内下滑。`
        : "题面已收录，开始按画面行号收录编辑器。";
      case "recording": return "正在收录编辑器新画面…";
      case "rescanning": return "15 秒未发现编辑器新页面，正在复扫…";
      case "rescanned":
      case "rescan_failed": return "编辑器复扫完成，可继续下滑或开始解题。";
    }
  }
  switch (progress.stage) {
    case "waiting": return "已收录题面第 1 屏。可继续向下滚动补充题面。";
    case "recording": return "正在收录新画面…";
    case "recorded": return "收录完成，已收录 " + progress.frames + " 屏。请继续向下滚动。";
    case "rescanning": return "15 秒未发现新页面，正在自动重新扫描…";
    case "rescanned": return "题面复扫完成。请继续下滑，或等待切换到编辑器收录。";
    case "rescan_failed": return "题面复扫未能读清。已收录的内容会保留。";
  }
}
