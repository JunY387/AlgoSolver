export const collectionStages = ["waiting", "recording", "recorded", "rescanning", "rescanned", "rescan_failed"] as const;
export type CollectionStage = (typeof collectionStages)[number];

export type CollectionProgress = {
  stage: "waiting" | "recording" | "recorded";
  frames: number;
  retryAt: null;
};

export function collectionProgress(frames: number, recording = false): CollectionProgress {
  return { stage: recording ? "recording" : frames <= 1 ? "waiting" : "recorded", frames, retryAt: null };
}

export type AnswerHold = { id: string; resumeAt?: number };

export function collectionMessage(progress: CollectionProgress, target: "statement" | "editor" = "statement"): string {
  if (target === "editor") {
    switch (progress.stage) {
      case "waiting":
      case "recorded": return progress.frames
        ? `已收录编辑器 ${progress.frames} 屏。可继续在编辑器内下滑。`
        : "题面已收录，开始按画面行号收录编辑器。";
      case "recording": return "正在收录编辑器新画面…";
    }
  }
  switch (progress.stage) {
    case "waiting": return "已收录题面第 1 屏。可继续向下滚动补充题面。";
    case "recording": return "正在收录新画面…";
    case "recorded": return "收录完成，已收录 " + progress.frames + " 屏。请继续向下滚动。";
  }
}
