"use client";

import { useEffect, useRef, useState } from "react";
import { chooseConflicts, editorConflicts, statementConflicts, applyStatementChoices, type Conflict } from "./capture-conflicts";
import { readLocatedRows } from "./editor-image-rows";
import { collectReadFrame, enrichReadFrame, maxReadFrames, type ReadFrame } from "./document-capture";
import { conflictPhoto, sourcePhotoPreview } from "./source-photo";
import type { FrameOutcome } from "./camera";
import { editorModes, readEditor } from "./editor-template";
import { collectEditorPage, editorCoverage, editorTemplate, editorGapMessage, startEditorCollection } from "./editor-collection";
import type { CaptureClick, CaptureControl, CaptureRequest, ManualCaptureRequest } from "./display-snapshot";
import type { EditorCollection } from "./editor-collection";
import type { AnswerEditor, EditorInfo } from "./editor-template";
import { finalizeStatementTranscript, mergeStatementTranscript, questionSections, sameQuestionNumber, plainTitle, continuesQuestion } from "./question-collection";
import type { QuestionSections } from "./question-collection";
import { collectionMessage, collectionProgress } from "./long-scan";
import type { AnswerHold, CollectionProgress } from "./long-scan";
import { historyFromEntry, saveScanHistory } from "./scan-history";

export type { QuestionSections } from "./question-collection";

export type ChoiceKind = "single_choice" | "multiple_choice";
type QuestionKind = "algorithm" | ChoiceKind;
export type ChoiceOption = { label: string; text: string };

export type ScanMode = "solve" | "read";

export type Answer = {
  readingCode?: boolean;
  unnumbered?: boolean;
  frameCount?: number;
  stitched?: boolean;
  inferredLines?: number[];
  assumptions?: string;
  firstLine?: number;
  status: "solved" | "unreadable" | "not_algorithm";
  kind?: QuestionKind;
  options?: ChoiceOption[];
  selectedOptions?: string[];
  spokenOptions?: ChoiceOption[];
  editor?: AnswerEditor;
  editorRows?: EditorCollection["rows"];
  title: string;
  statement: string;
  summary: string;
  approach: string;
  complexity: string;
  code: string;
  message: string;
};

type Review = (scope: string, conflicts: Conflict[]) => Promise<Set<Conflict>>;

type Recognition = {
  boxes?: string[];
  status: "detected" | "partial" | "unreadable" | "not_algorithm";
  kind: QuestionKind;
  options: ChoiceOption[];
  number: string;
  title: string;
  titleSource?: "statement";
  identity: string;
  statement: string;
  summary: string;
  message: string;
  continuation: "none" | "before" | "after" | "both" | "unknown";
  sections: QuestionSections;
  missing: string[];
  editor?: EditorInfo;
};

export type ScanVoiceEvent = {
  type: "recognized";
  question: Pick<Recognition, "number" | "title">;
} | {
  type: "solved";
  entryId: string;
  question: Pick<Recognition, "number" | "title">;
  answer: Answer;
};

export type ScanEntry = {
  readingCode?: boolean;
  unnumbered?: boolean;
  readFrames?: ReadFrame[];
  frameCount?: number;
  separatePages?: boolean;
  firstLine?: number;
  id: string;
  historyId: string;
  savedAt: number;
  historyVersion: number;
  problem: Recognition;
  phase: "collecting" | "solving" | "solved" | "failed";
  statementTranscript: string;
  statementPhoto?: string;
  editorPhoto?: string;
  answer?: Answer;
  error?: string;
  needsMore?: boolean;
  collection?: { frames: number; sections: QuestionSections; missing: string[] };
  editorCollection?: EditorCollection;
  partialAnswer?: boolean;
  forceSolve?: boolean;
};

type Run = {
  readingCode: boolean;
  imagesOnly: boolean;
  startedAt: Date;
  running: boolean;
  key: string;
  keyRevision: number;
  blockedKey: boolean;
  currentId: string | null;
  entries: Map<string, ScanEntry>;
  archived: Map<string, ScanEntry>;
  announced: Set<string>;
  reviews: Map<string, string>;
  checking: AbortController | null;
  previewReads: Map<ReadFrame, AbortController>;
  hold?: AnswerHold;
  captureControl?: CaptureControl & { entryId?: string };
  autoContinue: boolean;
  target: "statement" | "editor";
  undo?: { entry: ScanEntry; target: Run["target"] };
  manualCapture?: ManualCaptureRequest;
  solving: AbortController | null;
  message: string;
};

const emptySnapshot = {
  startedAt: null as Date | null,
  running: false,
  currentId: null as string | null,
  entries: [] as ScanEntry[],
  detectBusy: false,
  autoPaused: false,
  keyRevision: 0,
  pending: 0,
  long: null as CollectionProgress | null,
  hold: undefined as AnswerHold | undefined,
  captureControl: undefined as CaptureControl | undefined,
  manualCapture: undefined as ManualCaptureRequest | undefined,
  message: "对准题目，点「扫本题」开始收录。",
};

class AnalysisError extends Error {
  constructor(message: string, readonly status: number) { super(message); }
}

async function analyzeRequest(path: string, key: string, payload: FormData | object, signal: AbortSignal) {
  const headers: Record<string, string> = { "X-OpenAI-Key": key };
  const body = payload instanceof FormData ? payload : JSON.stringify(payload);
  if (typeof body === "string") headers["Content-Type"] = "application/json";
  const explaining = path === "/api/stitch-code";
  const solving = path === "/api/solve" || path === "/api/solve-recognized";
  const controller = new AbortController();
  const cancel = () => controller.abort();
  signal.addEventListener("abort", cancel, { once: true });
  if (signal.aborted) cancel();
  // Allow the server's three 120-second solve attempts and time to deliver the answer.
  const timeout = setTimeout(cancel, solving ? 370_000 : explaining ? 130_000 : 65_000);
  try {
    const response = await fetch(path, { method: "POST", headers, body, signal: controller.signal });
    const value: unknown = await response.json().catch(() => null);
    if (controller.signal.aborted) throw new Error("分析已取消。");
    if (!response.ok) {
      const message = isObject(value) && typeof value.error === "string"
        ? value.error : "分析服务未返回结果，请重试。";
      throw new AnalysisError(message, response.status);
    }
    return value;
  } catch (error) {
    if (signal.aborted || error instanceof AnalysisError) throw error;
    if (controller.signal.aborted) {
      throw new AnalysisError(explaining ? "解析超时，可以用已收录的代码重试。" : solving ? "解题请求超时，可用已收录题面重新解题。" : "识别请求超时，请重试扫描。", 504);
    }
    throw new AnalysisError("暂时无法连接分析服务，请检查网络后重试。", 503);
  } finally {
    clearTimeout(timeout);
    signal.removeEventListener("abort", cancel);
  }
}

export async function solvePhoto(photo: Blob, key: string, signal: AbortSignal): Promise<Answer> {
  const value = await analyzeRequest("/api/solve", key, photoForm(photo), signal);
  if (!isAnswer(value)) throw new Error("未收到完整的解题结果，请重试。");
  return value;
}

async function explainSource(entry: ScanEntry, key: string, signal: AbortSignal): Promise<Answer> {
  const frames = entry.readFrames;
  if (!frames?.length) throw new Error("请先收录画面。");
  const result = await analyzeRequest("/api/stitch-code", key, { frames }, signal);
  if (!isObject(result) || result.status !== "solved" || typeof result.approach !== "string" || !result.approach.trim() ||
      typeof result.code !== "string" || !result.code.trim()) {
    throw new Error(isObject(result) && typeof result.message === "string" && result.message
      ? result.message : "未收到有效解析。已保留画面，可补录或重试。");
  }
  const count = result.code.split("\n").length;
  const inferredLines = Array.isArray(result.inferredLines)
    ? result.inferredLines.filter(n => Number.isSafeInteger(n) && n >= 1 && n <= count) : [];
  return {
    status: "solved", kind: "algorithm", readingCode: true, firstLine: 1,
    stitched: true, inferredLines, assumptions: typeof result.assumptions === "string" ? result.assumptions : "",
    frameCount: frames.length, unnumbered: entry.unnumbered,
    title: typeof result.title === "string" && result.title.trim() ? result.title.trim().slice(0, 400) : entry.problem.title,
    statement: "", summary: typeof result.summary === "string" ? result.summary : "",
    approach: result.approach, complexity: typeof result.complexity === "string" ? result.complexity : "",
    code: result.code, message: typeof result.message === "string" ? result.message : "",
  };
}

export function useScanSession(onVoiceEvent: (event: ScanVoiceEvent) => void, isVoiceBusy: () => boolean, onNext?: () => void) {
  const activeRun = useRef<Run | null>(null);
  const callbacks = useRef({ onVoiceEvent, isVoiceBusy, onNext });
  const [snapshot, setSnapshot] = useState(emptySnapshot);

  useEffect(() => { callbacks.current = { onVoiceEvent, isVoiceBusy, onNext }; }, [onVoiceEvent, isVoiceBusy, onNext]);
  useEffect(() => () => {
    const run = activeRun.current;
    activeRun.current = null;
    if (run) release(run);
  }, []);

  function publish(run: Run) {
    if (activeRun.current !== run) return;
    // Entries are replaced when recognition or the answer changes. UI-only
    // updates (timer, camera status, etc.) need no archive write.
    for (const [id, entry] of run.entries) {
      const previous = run.archived.get(id);
      if (previous === entry) continue;
      const revised = { ...entry, historyVersion: (previous?.historyVersion ?? 0) + 1 };
      run.entries.set(id, revised);
      run.archived.set(id, revised);
      void saveScanHistory(historyFromEntry(revised), revised.historyVersion);
    }
    const current = run.currentId ? run.entries.get(run.currentId) : undefined;
    const collecting = current?.phase === "collecting" ? current : undefined;
    const failed = current?.phase === "failed" ? current : undefined;
    const target = run.target;
    const gap = !run.readingCode && current?.editorCollection && editorGapMessage(current.editorCollection);
    if (run.running && !run.hold && !run.blockedKey && (collecting || failed || !current)) {
      const entryId = current?.id;
      const canForceSolve = run.readingCode || (current && current.problem.kind !== "algorithm")
        ? undefined : !!current && hasAlgorithmInput(current);
      const canAdvance = run.readingCode ? !!current?.readFrames?.length : !!current && (current.problem.kind === "algorithm"
        ? !!canForceSolve && !gap && (target !== "editor" || !!current.editorCollection?.rows.length)
        : hasChoiceInput(current.problem));
      if (run.captureControl?.entryId !== entryId || run.captureControl?.target !== target) {
        run.captureControl = { id: crypto.randomUUID(), scanId: crypto.randomUUID(), entryId, target };
      }
      run.captureControl = { ...run.captureControl, canAdvance, canForceSolve, autoContinue: run.autoContinue,
        canReturn: current?.readingCode && current.answer ? true : undefined,
        readingCode: run.readingCode || undefined, imagesOnly: run.imagesOnly || undefined,
        unnumbered: current?.unnumbered, frameCount: current?.frameCount,
        canUndo: !!run.undo && run.undo.entry.id === entryId, editorGap: gap || undefined,
        busy: !!run.checking || (!!run.manualCapture && run.manualCapture.scanId === run.captureControl.scanId) };
    } else {
      run.captureControl = undefined;
    }
    const control = run.captureControl;
    if (run.manualCapture?.scanId !== control?.scanId) run.manualCapture = undefined;
    setSnapshot({
      startedAt: run.startedAt, running: run.running, currentId: run.currentId,
      entries: Array.from(run.entries.values()), detectBusy: !!run.checking,
      keyRevision: run.keyRevision, autoPaused: run.blockedKey,
      pending: run.solving ? 1 : 0, message: run.message,
      long: run.running && collecting ? collectionProgress(
        collecting.frameCount ?? (target === "editor" ? collecting.editorCollection : collecting.collection)?.frames ?? 0, !!run.checking) : null,
      hold: run.hold,
      captureControl: control && { id: control.id, target, unnumbered: control.unnumbered, frameCount: control.frameCount, readingCode: control.readingCode, imagesOnly: control.imagesOnly, scanId: control.scanId, canAdvance: control.canAdvance,
        canUndo: control.canUndo, canReturn: control.canReturn, canForceSolve: control.canForceSolve,
        autoContinue: control.autoContinue, editorGap: control.editorGap, busy: control.busy },
      manualCapture: run.manualCapture,
    });
  }

  function nextQuestion(expectedHistoryId?: string) {
    const run = activeRun.current;
    const entry = run?.currentId ? run.entries.get(run.currentId) : undefined;
    if (!run?.running || !entry || (expectedHistoryId !== undefined && entry.historyId !== expectedHistoryId)) return false;

    release(run);
    run.checking = null;
    run.solving = null;
    const saved = finalizeEntry(entry);
    run.entries.set(entry.id, entry.phase === "solving"
      ? { ...saved, phase: "failed", error: run.readingCode ? "已切换到下一题，本次解析已停止。" : "已切换到下一题，本次解题已停止。" } : saved);
    run.currentId = null;
    run.hold = undefined;
    run.captureControl = undefined;
    run.target = run.readingCode ? "editor" : "statement";
    run.undo = undefined;
    run.manualCapture = undefined;
    run.reviews.clear();
    run.message = run.blockedKey ? "请设置 OpenAI 密钥后继续。"
      : run.imagesOnly ? "请选择下一段代码的图片。" : run.readingCode ? "已切换。对准代码或相关说明，点「扫代码」。"
      : "已切换。对准新题后点「扫本题」或「扫编辑器」。";
    callbacks.current.onNext?.();
    publish(run);
    return true;
  }

  function resume(holdId: string) {
    const run = activeRun.current;
    if (run?.hold?.id === holdId) nextQuestion();
  }

  function isBusy() {
    return !!activeRun.current?.checking || isWorkflowBusy();
  }

  function isWorkflowBusy() {
    return !!activeRun.current?.solving || callbacks.current.isVoiceBusy();
  }

  function start(key: string, mode: ScanMode = "solve", imagesOnly = false) {
    if (activeRun.current?.running || isBusy()) return;
    const prior = activeRun.current;
    const run: Run = {
      readingCode: mode === "read", imagesOnly,
      startedAt: new Date(), running: true, key, keyRevision: 0, blockedKey: false,
      currentId: null, entries: new Map(), archived: new Map(), announced: new Set(), reviews: new Map(), checking: null, solving: null, previewReads: new Map(),
      autoContinue: !imagesOnly, target: mode === "read" ? "editor" : "statement",
      message: imagesOnly ? "请选择代码或说明图片。" : mode === "read" ? "点「扫代码」收录画面。无需行号，翻页可留几行重叠。"
        : "对准题目点「扫本题」。只有带行号的代码时可先点「扫编辑器」。",
    };
    activeRun.current = run;
    if (prior) release(prior);
    publish(run);
  }

  function reset() {
    const run = activeRun.current;
    if (run) release(run);
    activeRun.current = null;
    setSnapshot(emptySnapshot);
  }

  function stop() {
    const run = activeRun.current;
    if (!run?.running) return;
    run.running = false;
    cancelPreviews(run);
    run.hold = undefined;
    run.checking?.abort();
    run.checking = null;
    for (const [id, entry] of run.entries) run.entries.set(id, finalizeEntry(entry));
    run.message = run.readingCode ? "已结束本场代码收录。" : "扫描已结束，已整理收录题面。";
    publish(run);
  }

  function pauseDetection() {
    const run = activeRun.current;
    if (!run?.checking) return;
    run.checking.abort();
    run.checking = null;
    const current = run.currentId && run.entries.get(run.currentId);
    run.message = current ? entryMessage(current) : "请点击扫描。";
    publish(run);
  }

  function replaceKey(key: string) {
    const run = activeRun.current;
    if (!run) return;
    run.checking?.abort();
    run.checking = null;
    cancelPreviews(run);
    run.key = key;
    run.keyRevision++;
    run.blockedKey = !key;
    if (run.running && !run.hold) {
      run.message = key ? "密钥已更新，可以继续扫描。" : "请设置 OpenAI 密钥后继续。";
    }
    publish(run);
  }

  function startSolving(run: Run, collected: ScanEntry) {
    cancelPreviews(run);
    const entry = finalizeEntry(collected);
    const controller = new AbortController();
    run.solving = controller;
    run.message = run.readingCode ? `正在联想拼接 ${entry.frameCount} 屏并解析代码…`
      : entry.forceSolve ? "正在强制解题，按已有内容检查并补全代码…"
      : entry.problem.editor?.coverage === "complete" ? "题面与编辑器已收录，正在解题。" : "正在解题…";
    run.entries.set(entry.id, { ...entry, phase: "solving", error: undefined, needsMore: undefined });
    publish(run);
    void solveEntry(run, entry, controller);
  }

  async function solveEntry(run: Run, entry: ScanEntry, controller: AbortController) {
    const { number, title, summary, kind, options, sections, editor } = entry.problem;
    const transcript = entry.statementTranscript;
    // Keep sparse evidence separate from a complete template. Never collapse
    // missing rows into adjacent statements or invent blank source lines.
    const partial = editor?.coverage === "partial" ? entry.editorCollection : undefined;
    let needsMore = false;
    try {
      if (!run.key) throw new Error("请设置 OpenAI 密钥后重试。");
      const value = entry.readingCode ? await explainSource(entry, run.key, controller.signal)
        : await analyzeRequest("/api/solve-recognized", run.key, {
          number, title, titleSource: entry.problem.titleSource, statement: transcript || sections.template, summary, kind, options,
          template: sections.template || undefined, editor,
          editorRows: partial?.rows, editorLastLine: partial?.observedThrough ?? partial?.rows.at(-1)?.line,
          allowPartial: entry.partialAnswer || undefined, forceSolve: entry.forceSolve || undefined,
        }, controller.signal);
      if (activeRun.current !== run || controller.signal.aborted) return;
      const recognizedAnswer = isAnswer(value) && (value.kind ?? "algorithm") === kind;
      needsMore = recognizedAnswer && value.status === "unreadable" && kind === "algorithm";
      if (!recognizedAnswer || value.status !== "solved") {
        throw new Error(isAnswer(value) && value.message ? value.message : "未收到完整答案，可以重新解题。");
      }
      const latest = run.entries.get(entry.id) ?? entry;
      const answer = entry.readingCode ? value : { ...value, kind, options, title, statement: latest.statementTranscript || sections.template, summary: summary || value.summary };
      const problem = entry.readingCode ? { ...latest.problem, title: answer.title, summary: answer.summary } : latest.problem;
      run.entries.set(entry.id, { ...latest, problem, phase: "solved", collection: undefined, answer });
      run.undo = undefined;
      if (run.running) run.hold = { id: crypto.randomUUID() };
      run.message = run.running ? entryMessage({ ...latest, phase: "solved" }) : "扫描已结束。";
      if (!entry.readingCode) callbacks.current.onVoiceEvent({ type: "solved", entryId: entry.id, question: latest.problem, answer });
    } catch (error) {
      if (activeRun.current === run && !controller.signal.aborted) {
        const latest = run.entries.get(entry.id) ?? entry;
        const message = error instanceof Error ? error.message : "解题失败，请重试。";
        const failed: ScanEntry = { ...latest, phase: "failed", error: message, needsMore };
        run.entries.set(entry.id, failed);
        if (error instanceof AnalysisError && [401, 403].includes(error.status)) run.blockedKey = true;
        run.message = run.running ? entryMessage(failed) : "扫描已结束。";
      }
    } finally {
      if (run.solving === controller) run.solving = null;
      publish(run);
    }
  }

  function retry(id: string) {
    const run = activeRun.current;
    const entry = run?.entries.get(id);
    if (run?.key && !run.blockedKey && entry?.phase === "failed" && (!run.running || entry.id === run.currentId) && !isBusy()) {
      if (run.running) solveCurrent(run, entry, entry.forceSolve);
      else startSolving(run, entry);
    }
  }

  function solveCurrent(run: Run, entry: ScanEntry, forceSolve = false) {
    if (entry.problem.kind !== "algorithm") {
      if (hasChoiceInput(entry.problem)) solveReadyQuestion(run, entry);
      return;
    }
    const collection = entry.editorCollection ?? startEditorCollection();
    if (entry.readingCode) {
      if (!entry.readFrames?.length) {
        run.message = "请先收录画面。";
        return;
      }
      if (entry.answer) {
        run.entries.set(entry.id, { ...entry, phase: "solved" });
        run.hold = { id: crypto.randomUUID() };
        run.undo = undefined;
        run.message = "已返回当前代码的解析。";
        return;
      }
      startSolving(run, entry);
      return;
    }
    if (!hasAlgorithmInput(entry)) {
      run.message = "请先收录题面或带实际行号的代码。";
      return;
    }
    const coverage = editorCoverage(collection, true);
    if (!forceSolve && (coverage === "partial" || (run.target === "editor" && !collection.frames))) {
      run.message = editorGapMessage(collection) || "编辑器未拍清，可点「强制解题」或补拍。";
      return;
    }
    const template = editorTemplate(collection);
    const problem: Recognition = { ...entry.problem, editor: { mode: collection.mode, coverage },
      sections: { ...entry.problem.sections, template } };
    solveReadyQuestion(run, { ...entry, problem, forceSolve, partialAnswer: coverage === "partial" || entry.problem.status !== "detected" });
  }

  function appendCode(holdId: string) {
    const run = activeRun.current;
    const entry = run?.currentId ? run.entries.get(run.currentId) : undefined;
    if (!run?.running || !entry?.readingCode || entry.phase !== "solved" || run.hold?.id !== holdId || isBusy()) return;
    run.hold = undefined;
    // Keep the previous explanation until a changed frame is accepted. A
    // duplicate page or an accidental click can return without another request.
    run.entries.set(entry.id, { ...entry, phase: "collecting" });
    run.message = run.imagesOnly ? "已保留原代码，请选择下一张图片。" : "已保留原代码，翻页或点「加录代码」补充本题。";
    publish(run);
  }

  function handleCaptureRequest(request: CaptureRequest & { expired?: boolean }) {
    const run = activeRun.current;
    if (request.action === "next_question") {
      nextQuestion(request.id);
      return;
    }
    if (request.action === "append_code") {
      appendCode(request.id);
      return;
    }
    const control = run?.captureControl;
    if (!run?.running || run.blockedKey || !control || control.id !== request.id ||
        ("scanId" in request && request.scanId !== control.scanId) || run.manualCapture) return;
    const entry = run.currentId ? run.entries.get(run.currentId) : undefined;
    if (run.readingCode && (request.action === "scan_statement" || request.action === "finish_statement")) return;
    if (run.imagesOnly && (request.action === "scan_editor" || request.action === "toggle_auto")) return;
    // Consume each click exactly once, even when it cannot be acted on.
    if (request.expired || isBusy()) {
      run.message = request.expired ? "点击已超时，未拍摄。请重新点击。" : "仍在处理上一屏，请稍后重新点击。";
    } else if (request.action === "scan_statement" || request.action === "scan_editor") {
      const target = request.action === "scan_editor" ? "editor" : "statement";
      if (target === "editor" && entry && entry.problem.kind !== "algorithm") return;
      // Do not change the current target until the camera has taken this shot.
      run.manualCapture = request;
      run.message = run.readingCode ? "正在收录本屏…" : target === "editor" ? "正在拍摄编辑器，请保持行号可见。" : "正在拍摄本题，请保持画面稳定。";
      publish(run);
      return;
    } else if (request.action === "toggle_auto") {
      run.autoContinue = !run.autoContinue;
      run.message = !run.autoContinue ? "自动续扫已关闭，点击按钮逐屏收录。"
        : entry ? "自动续扫已开启，仅追加到本题。" : "自动续扫已开启，先点击拍摄首屏。";
    } else if (request.action === "undo_frame") {
      if (run.undo && run.undo.entry.id === entry?.id) {
        const removed = entry.readFrames?.at(-1);
        if (removed) {
          run.previewReads.get(removed)?.abort();
          run.previewReads.delete(removed);
        }
        run.entries.set(entry.id, run.undo.entry);
        run.target = run.undo.target;
        run.undo = undefined;
        run.reviews.clear();
        run.autoContinue = false;
        run.message = "已撤销上一屏并暂停续扫。调整画面后点击补拍。";
      }
    } else if (request.action === "force_solve") {
      if (entry && control.canForceSolve) solveCurrent(run, entry, true);
    } else if (entry && control.canAdvance) {
      if (request.action === "finish_statement" && entry.problem.kind === "algorithm" && entry.phase !== "failed") {
        run.target = "editor";
        run.message = "请拍清行号和对应代码。";
      } else {
        solveCurrent(run, entry);
      }
    } else {
      run.message = control.editorGap || (run.readingCode ? "请先收录画面。" : "请补充本题内容后再解题。");
    }
    run.captureControl = undefined;
    publish(run);
  }

  function click(action: CaptureClick) {
    const control = activeRun.current?.captureControl;
    if (!control?.scanId) return;
    handleCaptureRequest({ action, id: control.id, scanId: control.scanId });
  }

  function finishManualScan(scanId: string, error?: string) {
    const run = activeRun.current;
    if (!run?.running || run.manualCapture?.scanId !== scanId) return;
    run.manualCapture = undefined;
    if (error) run.message = error;
    run.captureControl = undefined;
    publish(run);
  }

  async function addCodeImage(photo: Blob) {
    const run = activeRun.current;
    const control = run?.captureControl;
    if (!run?.readingCode || !run.imagesOnly || !control?.scanId || control.busy || isBusy()) return null;
    const manual: ManualCaptureRequest = { action: "scan_editor", id: control.id, scanId: control.scanId };
    run.manualCapture = manual;
    return scanFrame(photo, manual, run.currentId);
  }

  async function scanFrame(photo: Blob, manual: ManualCaptureRequest | undefined, expectedEntryId?: string | null): Promise<FrameOutcome | null> {
    const run = activeRun.current;
    if (!run?.running || !run.key || run.hold || isBusy() || run.blockedKey ||
      (manual ? manual.scanId !== run.manualCapture?.scanId : !run.autoContinue || !run.currentId || !!run.manualCapture) ||
      (expectedEntryId !== undefined && run.currentId !== expectedEntryId)) return null;

    const controller = new AbortController();
    const key = run.key;
    run.checking = controller;
    const previousEntry = run.currentId ? run.entries.get(run.currentId) : undefined;
    const previousTarget = run.target;
    const editor = run.readingCode || (manual ? manual.action === "scan_editor" : previousTarget === "editor");
    run.target = editor ? "editor" : "statement";
    run.message = run.readingCode ? "正在收录画面和文字…" : editor ? "正在核对行号和代码…" : previousEntry ? "正在补拍本题…" : "正在识别题目…";
    publish(run);

    try {
      const preview = sourcePhotoPreview(photo, run.readingCode);
      if (run.readingCode) {
        if ((previousEntry?.frameCount ?? 0) >= maxReadFrames) {
          run.message = "本段已满，请先解析或撤销一屏。";
          return "ignored";
        }
        // Release the camera promptly even if an automatic capture's OCR
        // is slow. Each captured photo is immediately usable for analysis.
        const detection = analyzeRequest("/api/detect?part=editor&mode=read", key, photoForm(photo), controller.signal)
          .catch(error => ({ error }));
        const image = await preview;
        const pending = Symbol("image-ready");
        const value = image ? await Promise.race([detection,
          new Promise<typeof pending>(resolve => setTimeout(() => resolve(pending), 200))]) : await detection;
        if (activeRun.current !== run || !run.running || controller.signal.aborted || run.checking !== controller) return null;
        if (!manual && isObject(value) && value.error instanceof Error) throw value.error;
        // Older recognitions may have enriched the entry during this capture.
        const base = previousEntry ? run.entries.get(previousEntry.id)! : newEditorEntry(true);
        const update = collectReadFrame(base, value, image, !!manual || value === pending);
        run.message = update.message;
        if (update.pause) run.autoContinue = false;
        if (update.outcome === "detected") {
          if (previousEntry) run.undo = { entry: base, target: "editor" };
          run.currentId = update.entry.id;
          run.entries.set(update.entry.id, update.entry);
          run.captureControl = undefined;
          if (value === pending) {
            if (!update.pause) run.message = `已收录 ${update.entry.frameCount} 屏。可继续加录或直接解析。`;
            const frame = update.entry.readFrames!.at(-1)!;
            run.previewReads.set(frame, controller);
            void detection.then(result => {
              if (!run.previewReads.delete(frame) || controller.signal.aborted || activeRun.current !== run ||
                  !run.running || run.currentId !== base.id) return;
              const current = run.entries.get(base.id);
              const enriched = current && enrichReadFrame(current, frame, result);
              if (!current || !enriched) return;
              run.entries.set(base.id, enriched.entry);
              if (run.undo) {
                const undo = enrichReadFrame(run.undo.entry, frame, result);
                if (undo) run.undo.entry = undo.entry;
              }
              if (!run.checking && !run.manualCapture && current.readFrames?.at(-1) === frame) run.message = enriched.message;
              publish(run);
            });
          }
        }
        return update.outcome;
      }
      const review = async (scope: string, conflicts: Conflict[]) => {
        const decisions = await chooseConflicts(scope, conflicts, run.reviews, async pending => {
          const crop = await conflictPhoto(photo, pending.map(c => c.box!));
          if (!crop || controller.signal.aborted) return;
          const part = editor ? "editor-review" : "statement-review";
          try {
            const result = await analyzeRequest("/api/detect?part=" + part + "&n=" + pending.length, key, photoForm(crop), controller.signal);
            return isObject(result) ? result.items : undefined;
          } catch (error) {
            if (controller.signal.aborted) throw error;
            // Keep the previous reading on a failed review. Other new material still belongs to this frame.
            return;
          }
        });
        if (controller.signal.aborted || run.checking !== controller) throw new Error("扫描已取消。");
        return decisions;
      };
      const path = editor ? "/api/detect?part=editor" : previousEntry
        ? "/api/detect?part=statement&locate=1&current=" + previousEntry.problem.kind
        : "/api/detect?part=statement&collect=1";
      const [value, image] = await Promise.all([analyzeRequest(path, key, photoForm(photo), controller.signal), preview]);
      if (activeRun.current !== run || !run.running || controller.signal.aborted) return null;
      run.blockedKey = false;
      let outcome: FrameOutcome;
      if (editor) {
        outcome = await acceptEditorFrame(run, previousEntry, value, review);
      } else {
        const recognition = readRecognition(value, previousEntry?.problem.kind);
        if (!recognition) throw new Error("未收到有效的题目识别结果。");
        if (recognition.status !== "detected" && recognition.status !== "partial") {
          run.message = "未读到清晰题面。请等滚动停止，避开反光后再点「扫本题」。";
          return recognition.status === "unreadable" ? "unreadable" : "ignored";
        }
        if (!manual && previousEntry && needsConfirmation(previousEntry.problem, recognition)) {
          run.autoContinue = false;
          run.message = "画面可能换题，已暂停且未合并。仍是本题请点「扫本题」，否则点「下一题」。";
          return "ignored";
        }
        outcome = await acceptRecognition(run, recognition, review);
      }
      if (activeRun.current !== run || run.checking !== controller || controller.signal.aborted) return null;
      const accepted = run.currentId ? run.entries.get(run.currentId) : undefined;
      if (accepted && accepted !== previousEntry && outcome === "detected") {
        if (previousEntry) run.undo = { entry: previousEntry, target: previousTarget };
        if (image) run.entries.set(accepted.id, editor ? { ...accepted, editorPhoto: image } : { ...accepted, statementPhoto: image });
        // A stale remote solve/undo click must not apply to a newer set of frames.
        run.captureControl = undefined;
      }
      return outcome;
    } catch (error) {
      if (activeRun.current !== run || !run.running || controller.signal.aborted) return null;
      if (run.key === key) {
        run.message = error instanceof Error ? error.message : "识别失败，请再次扫描。";
        if (error instanceof AnalysisError && [401, 403].includes(error.status)) run.blockedKey = true;
      }
      return "retry";
    } finally {
      if (run.checking === controller) {
        run.checking = null;
        if (manual) {
          run.manualCapture = undefined;
          run.captureControl = undefined;
        }
      }
      publish(run);
    }
  }

  async function acceptEditorFrame(run: Run, existing: ScanEntry | undefined, value: unknown, review: Review): Promise<FrameOutcome> {
    if (isObject(value) && value.unnumbered === true) {
      run.message = "解题模式必须拍清编辑器的实际行号。";
      return "unreadable";
    }
    // Visible numbers beyond the captured code are evidence of a gap, never blank rows.
    if (existing && isObject(value) && value.status === "unreadable" &&
        typeof value.firstLine === "number" && Number.isSafeInteger(value.firstLine) && value.firstLine > 0 &&
        typeof value.lastLine === "number" && Number.isSafeInteger(value.lastLine) && value.lastLine >= value.firstLine) {
      const prior = existing.editorCollection ?? startEditorCollection();
      if (value.lastLine > (prior.observedThrough ?? prior.rows.at(-1)?.line ?? 0)) {
        const collection = { ...prior, observedThrough: value.lastLine, endLine: undefined };
        run.entries.set(existing.id, { ...existing, editorCollection: collection, phase: "collecting", error: undefined, needsMore: undefined });
        run.message = editorGapMessage(collection);
        return "detected";
      }
    }
    const rows = isObject(value) ? readLocatedRows(value.rows) : [];
    if (!isObject(value) || value.status !== "visible" || !rows.length ||
        typeof value.firstLine !== "number" || !Number.isSafeInteger(value.firstLine) || value.firstLine < 1 ||
        typeof value.lastLine !== "number" || !Number.isSafeInteger(value.lastLine) || value.lastLine < value.firstLine) {
      run.message = existing && hasAlgorithmInput(existing)
        ? "本屏未对上实际行号，已保留原收录。可点「强制解题」或补拍编辑器。"
        : "未对上实际行号。请拍清行号和代码，或点「扫本题」收录题面。";
      return "unreadable";
    }
    const entry = existing ?? newEditorEntry(false);
    const mode = editorModes.find(candidate => candidate === value.mode) ?? "unknown";
    const prior = entry.editorCollection ?? startEditorCollection();
    const conflicts = editorConflicts(prior.rows, rows);
    const accepted = await review(entry.id, conflicts);
    if (activeRun.current !== run || !run.running || !run.checking || run.checking.signal.aborted || run.currentId !== (existing?.id ?? null)) return "ignored";
    const decisions = new Map(conflicts.map(c => [c.line!, c]));
    const base = accepted.size ? { ...prior, rows: prior.rows.map(row => {
      const change = decisions.get(row.line);
      return change && accepted.has(change) ? { ...row, text: change.incoming } : row;
    }) } : prior;
    const safeRows = rows.filter(row => !decisions.has(row.line) || accepted.has(decisions.get(row.line)!));
    let collection = collectEditorPage(base, {
      firstLine: value.firstLine, lastLine: value.lastLine, rows: safeRows, mode, atEnd: value.atEnd === true,
    });
    if (accepted.size && collection.frames === prior.frames) collection = { ...collection, frames: prior.frames + 1 };
    if (collection === prior) {
      run.message = editorGapMessage(prior) || (prior.frames ? "本屏没有新增可核对的代码行。" : "未读到有效行号，请重新拍摄。");
      return "ignored";
    }
    run.currentId = entry.id;
    run.entries.set(entry.id, { ...entry, phase: "collecting", error: undefined, needsMore: undefined,
      editorCollection: collection });
    run.message = editorGapMessage(collection) ||
      `已核对第 1–${collection.rows.length} 行。请确认已拍到最后一行，或继续下滚补拍。`;
    return "detected";
  }

  async function acceptRecognition(run: Run, frame: Recognition, review: Review): Promise<FrameOutcome> {
    const entry = run.currentId ? run.entries.get(run.currentId) : undefined;
    const observedText = frame.statement.trim() ? frame.statement : questionSections
      .filter(section => section !== "template").map(section => frame.sections[section]).filter(Boolean).join("\n\n");
    if (!entry) {
      if (!observedText.trim() && !frame.options.length) {
        run.message = "请对准要收录的题面。";
        return "ignored";
      }
      const title = frame.title.trim() || Array.from(observedText.trim().split(/\r?\n/, 1)[0]).slice(0, 80).join("") || "未命名题目";
      const problem: Recognition = { ...frame, title, titleSource: frame.title.trim() ? frame.titleSource : "statement",
        statement: observedText };
      const id = crypto.randomUUID();
      run.currentId = id;
      saveCollection(run, { id, historyId: crypto.randomUUID(), savedAt: Date.now(), historyVersion: 0, problem,
        phase: "collecting", statementTranscript: mergeStatementTranscript("", observedText) }, 1);
      return "detected";
    }

    let previousText = entry.statementTranscript;
    let incomingText = observedText;
    const conflicts = statementConflicts(previousText, incomingText, frame.boxes);
    if (conflicts.length) {
      const decisions = await review(entry.id, conflicts);
      if (activeRun.current !== run || !run.running || run.currentId !== entry.id) return "ignored";
      const chosen = applyStatementChoices(previousText, incomingText, conflicts, decisions);
      previousText = chosen.current;
      incomingText = chosen.frame;
    }

    const previous = entry.problem;
    const statement = mergeStatementTranscript(previousText, incomingText,
      previous.continuation === "before" && frame.continuation === "after");
    const sections = { ...previous.sections };
    for (const key of questionSections) {
      if (frame.sections[key]) sections[key] = mergeStatementTranscript(sections[key], frame.sections[key]);
    }
    const options = mergeChoiceOptions(previous.options, frame.options);
    const complete = previous.status === "detected" || frame.status === "detected";
    const newTitle = previous.titleSource === "statement" && frame.title.trim() && (!frame.titleSource || !previous.statement);
    const number = previous.number || frame.number;
    const changed = statement !== entry.statementTranscript || options !== previous.options || newTitle ||
      number !== previous.number || (complete && previous.status !== "detected") ||
      questionSections.some(key => sections[key] !== previous.sections[key]);
    if (!changed) {
      run.message = entry.phase === "failed" ? entryMessage(entry) : "本屏已收录，无需重复拍摄。";
      return "detected";
    }
    const problem: Recognition = { ...previous, number, statement, sections, options,
      title: newTitle ? frame.title : previous.title, titleSource: newTitle ? frame.titleSource : previous.titleSource,
      status: complete ? "detected" : "partial", continuation: complete ? "none" : frame.continuation,
      missing: complete ? [] : frame.missing };
    saveCollection(run, { ...entry, problem, statementTranscript: statement, phase: "collecting",
      error: undefined, needsMore: undefined }, (entry.collection?.frames ?? 0) + 1);
    return "detected";
  }

  function solveReadyQuestion(run: Run, entry: ScanEntry) {
    if (!run.announced.has(entry.id)) {
      run.announced.add(entry.id);
      callbacks.current.onVoiceEvent({ type: "recognized", question: entry.problem });
    }
    startSolving(run, entry);
  }

  return {
    snapshot, start, stop, reset, resume, appendCode, addCodeImage, nextQuestion, pauseDetection, replaceKey, scanFrame, retry, isBusy, isWorkflowBusy,
    finishManualScan, click, handleCaptureRequest,
  };
}

function newEditorEntry(readingCode: boolean): ScanEntry {
  const sections = Object.fromEntries(questionSections.map(section => [section, ""])) as QuestionSections;
  return { id: crypto.randomUUID(), historyId: crypto.randomUUID(), savedAt: Date.now(), historyVersion: 0,
    phase: "collecting", statementTranscript: "", readingCode: readingCode || undefined,
    problem: { kind: "algorithm", status: "partial", sections, options: [], number: "", title: readingCode ? "代码片段" : "编辑器题目",
      titleSource: "statement", statement: "", identity: "", summary: "", message: "", missing: [], continuation: "unknown" } };
}

// A different heading is a reason to pause automatic merging, never to change the question.
function needsConfirmation(previous: Recognition, frame: Recognition) {
  if (!previous.statement || previous.statement.trim() === frame.statement.trim()) return false;
  if (previous.number && frame.number && !sameQuestionNumber(previous.number, frame.number)) return true;
  if (continuesQuestion([previous], frame)) return false;
  if (!previous.titleSource && !frame.titleSource && previous.title && frame.title) {
    return plainTitle(previous.title) !== plainTitle(frame.title);
  }
  return previous.status === "detected" && frame.status === "detected" && !previous.statement.includes(frame.statement.trim());
}

function finalizeEntry(entry: ScanEntry): ScanEntry {
  if (entry.readingCode && entry.answer && entry.phase === "collecting") return { ...entry, phase: "solved" };
  if (entry.problem.kind !== "algorithm" || !entry.statementTranscript) return entry;
  const transcript = finalizeStatementTranscript(entry.statementTranscript);
  if (!transcript || transcript === entry.statementTranscript) return entry;
  return { ...entry, statementTranscript: transcript, problem: { ...entry.problem, statement: transcript },
    answer: entry.answer && { ...entry.answer, statement: transcript } };
}

function hasAlgorithmInput(entry: ScanEntry) {
  return !!entry.statementTranscript.trim() || !!entry.editorCollection?.rows.some(row => row.text.trim());
}

function hasChoiceInput(problem: Recognition) {
  return !!problem.statement.trim() && problem.options.length >= 2 &&
    problem.options.every((option, index) => option.label === String.fromCharCode(65 + index));
}

function mergeChoiceOptions(previous: ChoiceOption[], observed: ChoiceOption[]) {
  if (!observed.length) return previous;
  const byLabel = new Map(previous.map(option => [option.label, option]));
  let changed = false;
  for (const option of observed) {
    const old = byLabel.get(option.label);
    if (old && old.text.includes(option.text)) continue;
    const text = !old || option.text.includes(old.text) ? option.text : mergeStatementTranscript(old.text, option.text);
    if (old?.text === text) continue;
    byLabel.set(option.label, { label: option.label, text });
    changed = true;
  }
  return changed ? [...byLabel.values()].sort((a, b) => a.label.localeCompare(b.label)) : previous;
}

function entryMessage(entry: ScanEntry) {
  if (entry.readingCode) {
    if (entry.phase === "solved") return "解析完成，可查看拼接稿、核对原屏或继续加录。";
    if (entry.phase === "failed") return "解析未完成。可补录代码或重新解析。";
    return entry.phase === "solving" ? "正在解析代码…" : "正在收录代码，可以继续翻页。";
  }
  if (entry.phase === "collecting") return "正在收录本题，可以继续翻页。";
  if (entry.phase === "solved") return entry.partialAnswer ? "解题完成。答案基于已收录内容，点「下一题」切换。" : "解题完成。点「下一题」切换。";
  if (entry.phase === "failed") {
    return entry.needsMore ? "部分信息未确认。可点「强制解题」或继续补拍。" : "本次解题未完成。可用已收录题面重新解题。";
  }
  return "正在解题…";
}

function saveCollection(run: Run, entry: ScanEntry, frames: number) {
  const { sections, missing } = entry.problem;
  const updated = { ...entry, collection: { frames, sections, missing } };
  run.entries.set(entry.id, updated);
  run.message = collectionMessage(collectionProgress(frames));
}

function cancelPreviews(run: Run) {
  for (const controller of run.previewReads.values()) controller.abort();
  run.previewReads.clear();
}

function release(run: Run) {
  cancelPreviews(run);
  run.checking?.abort();
  run.solving?.abort();
}

function photoForm(photo: Blob) {
  const form = new FormData();
  form.set("photo", photo, "problem.jpg");
  return form;
}

function isObject(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object";
}

export function isAnswer(value: unknown): value is Answer {
  if (!isObject(value) || !["solved", "unreadable", "not_algorithm"].includes(String(value.status)) ||
    !["title", "statement", "summary", "approach", "complexity", "code", "message"].every(key => typeof value[key] === "string")) return false;
  const editor = value.editor;
  if (editor !== undefined && (!isObject(editor) || !readEditor(editor.mode, editor.coverage) || typeof editor.template !== "string")) return false;
  const spokenOptions = value.spokenOptions;
  if (spokenOptions !== undefined && !isOptions(spokenOptions)) return false;
  if (value.kind === undefined || value.kind === "algorithm") return true;
  if (!isChoiceKind(value.kind) || !isOptions(value.options) || !Array.isArray(value.selectedOptions) ||
    !value.selectedOptions.every(label => typeof label === "string")) return false;
  if (value.status !== "solved") return true;
  const labels = new Set(value.options.map(option => option.label));
  const selected = new Set(value.selectedOptions);
  const spokenLabels = new Set(spokenOptions?.map(option => option.label));
  return labels.size >= 2 && selected.size === value.selectedOptions.length &&
    (value.kind === "single_choice" ? selected.size === 1 : selected.size >= 1) &&
    [...selected].every(label => labels.has(label)) &&
    spokenLabels.size === (spokenOptions?.length ?? 0) && [...spokenLabels].every(label => selected.has(label));
}

export function isChoiceKind(value: unknown): value is ChoiceKind {
  return value === "single_choice" || value === "multiple_choice";
}

function isOptions(value: unknown): value is ChoiceOption[] {
  return Array.isArray(value) && value.every(option => isObject(option) && typeof option.label === "string" &&
    /^[A-Z]$/.test(option.label) && typeof option.text === "string" && !!option.text.trim());
}

function readRecognition(value: unknown, currentKind?: QuestionKind): Recognition | null {
  if (!isObject(value) || !["detected", "partial", "unreadable", "not_algorithm"].includes(String(value.status)) ||
    !["number", "title", "identity", "statement", "summary", "message"].every(key => typeof value[key] === "string")) return null;
  const kind = currentKind ?? value.kind ?? "algorithm";
  if (kind !== "algorithm" && !isChoiceKind(kind)) return null;
  const options = isOptions(value.options) ? value.options : [];
  if (value.status === "detected" && ((!value.statement && !currentKind) || (kind !== "algorithm" && options.length < 2))) return null;
  const observed = isObject(value.sections) ? value.sections : {};
  const sections = Object.fromEntries(questionSections.map(section =>
    [section, typeof observed[section] === "string" ? observed[section] : ""])) as QuestionSections;
  if ((value.status === "partial" || value.status === "detected") && !value.statement && !options.length && !Object.values(sections).some(Boolean)) return null;
  const missing = Array.isArray(value.missing) ? value.missing.filter((item): item is string => typeof item === "string" && !!item.trim()) : [];
  const continuation = ["none", "before", "after", "both", "unknown"].includes(String(value.continuation))
    ? value.continuation : "unknown";
  const editor = isObject(value.editor) ? readEditor(value.editor.mode, value.editor.coverage) : undefined;
  return { ...value, kind, options, sections, missing, continuation, editor } as Recognition;
}
