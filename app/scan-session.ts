"use client";

import { useEffect, useRef, useState } from "react";
import { chooseConflicts, editorConflicts, statementConflicts, applyStatementChoices, type Conflict } from "./capture-conflicts";
import { readLocatedRows } from "./editor-image-rows";
import { conflictPhoto, sourcePhotoPreview } from "./source-photo";
import type { FrameOutcome } from "./camera";
import { editorModes, readEditor } from "./editor-template";
import { collectEditorPage, editorCoverage, editorTemplate, readEditorRows, startEditorCollection } from "./editor-collection";
import type { CaptureControl, CaptureRequest, ManualCaptureRequest } from "./display-snapshot";
import type { EditorCollection } from "./editor-collection";
import type { AnswerEditor, EditorCoverage, EditorInfo } from "./editor-template";
import { continuesQuestion, finalizeStatementTranscript, hasFragment, mergeStatementTranscript, questionSections, sameQuestionHeading, sameQuestionNumber } from "./question-collection";
import type { QuestionSections } from "./question-collection";
import { answerHoldMs, collectionMessage, dueCollectionRetry, recordCollectionFrame, restoreCollectionWindow, startCollectionWindow } from "./long-scan";
import type { AnswerHold, CollectionProgress } from "./long-scan";
import { historyFromEntry, saveScanHistory } from "./scan-history";

export type { QuestionSections } from "./question-collection";

export type ChoiceKind = "single_choice" | "multiple_choice";
type QuestionKind = "algorithm" | ChoiceKind;
export type ChoiceOption = { label: string; text: string };

export type Answer = {
  status: "solved" | "unreadable" | "not_algorithm";
  kind?: QuestionKind;
  options?: ChoiceOption[];
  selectedOptions?: string[];
  spokenOptions?: ChoiceOption[];
  editor?: AnswerEditor;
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
  explicitlyAttached?: true;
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
};

type Run = {
  startedAt: Date;
  running: boolean;
  key: string;
  keyRevision: number;
  blockedKey: boolean;
  currentId: string | null;
  entries: Map<string, ScanEntry>;
  archived: Map<string, ScanEntry>;
  fragments: Map<string, Recognition[]>;
  announced: Set<string>;
  reviews: Map<string, string>;
  checking: AbortController | null;
  long?: { entryId: string; target?: "editor"; progress: CollectionProgress; timedRetry?: number };
  hold?: AnswerHold;
  captureControl?: CaptureControl & { entryId?: string };
  pendingCapture?: CaptureRequest;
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
  message: "拍清题干和全部选项，或算法题的样例。",
};

class AnalysisError extends Error {
  constructor(message: string, readonly status: number) { super(message); }
}

async function analyzeRequest(path: string, key: string, payload: FormData | object, signal: AbortSignal) {
  const headers: Record<string, string> = { "X-OpenAI-Key": key };
  const body = payload instanceof FormData ? payload : JSON.stringify(payload);
  if (typeof body === "string") headers["Content-Type"] = "application/json";
  const solving = path === "/api/solve" || path === "/api/solve-recognized";
  const controller = new AbortController();
  const cancel = () => controller.abort();
  signal.addEventListener("abort", cancel, { once: true });
  if (signal.aborted) cancel();
  // Allow the server's three 120-second solve attempts and time to deliver the answer.
  const timeout = setTimeout(cancel, solving ? 370_000 : 65_000);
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
      throw new AnalysisError(solving ? "解题请求超时，可用已收录题面重新解题。" : "识别请求超时，请重试扫描。", 504);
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

export function useScanSession(onVoiceEvent: (event: ScanVoiceEvent) => void, isVoiceBusy: () => boolean) {
  const activeRun = useRef<Run | null>(null);
  const callbacks = useRef({ onVoiceEvent, isVoiceBusy });
  const [snapshot, setSnapshot] = useState(emptySnapshot);

  useEffect(() => { callbacks.current = { onVoiceEvent, isVoiceBusy }; }, [onVoiceEvent, isVoiceBusy]);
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
    if (run.running && !run.hold && (collecting || failed || !current || current.phase === "solved")) {
      const target = collecting?.editorCollection || failed?.problem.kind === "algorithm" ? "editor" : "statement";
      const entryId = collecting?.id ?? failed?.id;
      if (run.captureControl?.entryId !== entryId || run.captureControl?.target !== target) {
        run.captureControl = { id: crypto.randomUUID(), scanId: crypto.randomUUID(), entryId, target,
          canAdvance: !!(collecting || failed) };
      }
    } else {
      run.captureControl = undefined;
    }
    const control = run.captureControl;
    if (run.pendingCapture?.id !== control?.id) run.pendingCapture = undefined;
    if (run.manualCapture?.scanId !== control?.scanId) run.manualCapture = undefined;
    setSnapshot({
      startedAt: run.startedAt, running: run.running, currentId: run.currentId,
      entries: Array.from(run.entries.values()), detectBusy: !!run.checking,
      keyRevision: run.keyRevision, autoPaused: run.blockedKey,
      pending: run.solving ? 1 : 0, message: run.message,
      long: run.running && run.long ? run.long.progress : null,
      hold: run.hold,
      captureControl: control && { id: control.id, target: control.target, scanId: control.scanId, canAdvance: control.canAdvance },
      manualCapture: run.manualCapture,
    });
  }

  function resume(holdId: string) {
    const run = activeRun.current;
    if (!run?.running || run.hold?.id !== holdId) return;
    run.hold = undefined;
    run.currentId = null;
    run.message = run.blockedKey ? "请设置 OpenAI 密钥后继续。" : "已继续检测。请对准下一题。";
    publish(run);
  }

  useEffect(() => {
    const hold = snapshot.hold;
    if (!hold) return;
    const checkDeadline = () => {
      if (Date.now() >= hold.resumeAt) resume(hold.id);
    };
    const timer = window.setTimeout(() => resume(hold.id), Math.max(0, hold.resumeAt - Date.now()));
    document.addEventListener("visibilitychange", checkDeadline);
    window.addEventListener("pageshow", checkDeadline);
    return () => {
      window.clearTimeout(timer);
      document.removeEventListener("visibilitychange", checkDeadline);
      window.removeEventListener("pageshow", checkDeadline);
    };
  }, [snapshot.hold]);

  function isBusy() {
    return !!activeRun.current?.checking || isWorkflowBusy();
  }

  function isWorkflowBusy() {
    return !!activeRun.current?.solving || callbacks.current.isVoiceBusy();
  }

  function start(key: string) {
    if (activeRun.current?.running || isBusy()) return;
    const prior = activeRun.current;
    const run: Run = {
      startedAt: new Date(), running: true, key, keyRevision: 0, blockedKey: false,
      currentId: null, entries: new Map(), archived: new Map(), fragments: new Map(), announced: new Set(), reviews: new Map(), checking: null, solving: null,
      message: "自动扫描已开启。对准题目开头或完整题面，并保持手机稳定。",
    };
    activeRun.current = run;
    if (prior) release(prior);
    publish(run);
  }

  function stop() {
    const run = activeRun.current;
    if (!run?.running) return;
    run.running = false;
    run.long = undefined;
    run.hold = undefined;
    run.checking?.abort();
    run.checking = null;
    for (const [id, entry] of run.entries) run.entries.set(id, finalizeEntryStatement(entry));
    run.message = "扫描已结束，已整理收录题面。";
    publish(run);
  }

  function pauseDetection() {
    const run = activeRun.current;
    if (!run?.checking) return;
    run.checking.abort();
    run.checking = null;
    const current = run.currentId && run.entries.get(run.currentId);
    run.message = current ? entryMessage(current) : "自动扫描已开启。";
    publish(run);
  }

  function replaceKey(key: string) {
    const run = activeRun.current;
    if (!run) return;
    run.checking?.abort();
    run.checking = null;
    run.key = key;
    run.keyRevision++;
    run.blockedKey = !key;
    if (run.running && !run.hold) {
      run.message = key ? "密钥已更新，可以继续扫描。" : "请设置 OpenAI 密钥后继续。";
    }
    publish(run);
  }

  function startSolving(run: Run, collected: ScanEntry) {
    const entry = finalizeEntryStatement(collected);
    const controller = new AbortController();
    run.solving = controller;
    run.long = undefined;
    run.message = entry.problem.editor?.coverage === "complete" ? "题面与编辑器已收录，正在解题。" : "正在解题…";
    run.entries.set(entry.id, { ...entry, phase: "solving", error: undefined, needsMore: undefined });
    publish(run);
    void solveEntry(run, entry, controller);
  }

  async function solveEntry(run: Run, entry: ScanEntry, controller: AbortController) {
    const { number, title, summary, kind, options, sections, editor } = entry.problem;
    const transcript = entry.statementTranscript;
    let needsMore = false;
    try {
      if (!run.key) throw new Error("请设置 OpenAI 密钥后重试。");
      const value = await analyzeRequest("/api/solve-recognized", run.key, {
        number, title, titleSource: entry.problem.titleSource, statement: transcript, summary, kind, options,
        template: sections.template || undefined, editor,
        allowPartial: entry.partialAnswer || undefined,
      }, controller.signal);
      if (activeRun.current !== run || controller.signal.aborted) return;
      const recognizedAnswer = isAnswer(value) && (value.kind ?? "algorithm") === kind;
      needsMore = recognizedAnswer && value.status === "unreadable" && kind === "algorithm";
      if (!recognizedAnswer || value.status !== "solved") {
        throw new Error(isAnswer(value) && value.message ? value.message : "未收到完整答案，可以重新解题。");
      }
      const latest = run.entries.get(entry.id) ?? entry;
      const answer = { ...value, kind, options, title, statement: latest.statementTranscript, summary: summary || value.summary };
      run.entries.set(entry.id, { ...latest, phase: "solved", collection: undefined, answer });
      run.fragments.delete(entry.id);
      if (run.running) run.hold = { id: crypto.randomUUID(), resumeAt: Date.now() + answerHoldMs };
      run.message = !run.running ? "扫描已结束。"
        : entry.partialAnswer ? "解题完成。答案基于已收录内容，20 分钟后自动继续检测。" : "解题完成，20 分钟后自动继续检测。";
      callbacks.current.onVoiceEvent({ type: "solved", entryId: entry.id, question: latest.problem, answer });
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
    if (run?.key && !run.blockedKey && entry?.phase === "failed" && !isBusy()) {
      startSolving(run, entry);
    }
  }

  function beginEditor(run: Run, entry: ScanEntry) {
    const collection = entry.editorCollection ?? startEditorCollection();
    run.entries.set(entry.id, { ...finalizeEntryStatement(entry), phase: "collecting", error: undefined, needsMore: undefined,
      partialAnswer: entry.problem.status !== "detected", editorCollection: collection });
    const progress = startCollectionWindow(collection.frames, Date.now());
    run.long = { entryId: entry.id, target: "editor", progress };
    run.message = collectionMessage(progress, "editor");
    publish(run);
  }

  function completeEditor(run: Run, entry: ScanEntry, collection: EditorCollection, coverage: EditorCoverage) {
    const problem: Recognition = { ...entry.problem,
      editor: { mode: collection.mode, coverage },
      sections: { ...entry.problem.sections, template: editorTemplate(collection) },
    };
    solveReadyQuestion(run, { ...entry, problem, editorCollection: collection,
      partialAnswer: entry.partialAnswer || coverage !== "complete" });
  }

  function skipEditor() {
    const run = activeRun.current;
    const entry = run?.currentId ? run.entries.get(run.currentId) : undefined;
    if (!run?.running || !run.key || run.blockedKey || entry?.phase !== "collecting" ||
        !entry.editorCollection || entry.editorCollection.frames || isBusy()) return;
    completeEditor(run, entry, entry.editorCollection, "not_visible");
  }

  function finishCurrentCollection(trigger: "end" | "display" = "end") {
    const run = activeRun.current;
    const entry = run?.currentId ? run.entries.get(run.currentId) : undefined;
    if (!run?.running || !run.key || run.blockedKey || entry?.phase !== "collecting" || isWorkflowBusy()) return;
    if (run.checking) return;
    if (!entry.editorCollection) {
      beginEditor(run, entry);
      return;
    }
    const { editorCollection } = entry;
    if (trigger === "end" && !editorCollection.frames) return;
    const coverage = editorCoverage(editorCollection, trigger === "end");
    completeEditor(run, entry, editorCollection, coverage);
  }

  function handleCaptureRequest(request: CaptureRequest) {
    const run = activeRun.current;
    const control = run?.captureControl;
    if (!run?.running || run.blockedKey || control?.id !== request.id) return;
    const entry = run.currentId ? run.entries.get(run.currentId) : undefined;
    if (entry?.phase === "failed" && control.entryId === entry.id) {
      if (run.checking) { run.pendingCapture = request; return; }
      if ("scanId" in request) {
        if (request.scanId !== control.scanId || request.action !== "scan_editor" || entry.problem.kind !== "algorithm") return;
        beginEditor(run, entry);
      } else {
        retry(entry.id);
        return;
      }
    }
    if ("scanId" in request) {
      if (request.scanId !== control.scanId || request.scanId === run.manualCapture?.scanId ||
          request.action !== (control.target === "statement" ? "scan_statement" : "scan_editor")) return;
      run.manualCapture = request;
      publish(run);
      return;
    }
    if (!control.canAdvance || run.currentId !== control.entryId ||
        request.action !== (control.target === "statement" ? "finish_statement" : "solve_editor")) return;
    if (run.checking) {
      run.pendingCapture = request;
    } else {
      finishCurrentCollection("display");
    }
  }

  function finishManualScan(scanId: string) {
    const run = activeRun.current;
    if (!run?.running || run.captureControl?.scanId !== scanId) return;
    run.manualCapture = undefined;
    run.captureControl.scanId = crypto.randomUUID();
    publish(run);
  }

  function tickCollection(canCapture: boolean, settling: boolean): number | null {
    const run = activeRun.current;
    const window = run?.long;
    if (!run?.running || !run.key || !window || run.blockedKey || isWorkflowBusy() ||
        !canCapture || settling || run.checking) return null;
    const retry = dueCollectionRetry(window.progress, Date.now());
    if (retry === null) return null;
    window.timedRetry = retry;
    window.progress = { ...window.progress, stage: "rescanning", retryAt: null };
    run.message = collectionMessage(window.progress, window.target);
    publish(run);
    return retry;
  }

  function finishTimedScan(deadline: number, readable: boolean) {
    const run = activeRun.current;
    const window = run?.long;
    if (!run?.running || !window || window.timedRetry !== deadline || window.progress.stage !== "rescanning") return;
    window.timedRetry = undefined;
    const wasRescanning = run.message === collectionMessage(window.progress, window.target);
    window.progress = { ...window.progress, stage: readable ? "rescanned" : "rescan_failed" };
    if (!run.blockedKey && (readable || wasRescanning)) {
      run.message = collectionMessage(window.progress, window.target);
    }
    publish(run);
  }

  async function scanFrame(photo: Blob, manual: boolean, attachToCurrent = false, timedDeadline?: number): Promise<FrameOutcome | null> {
    const run = activeRun.current;
    if (!run?.running || !run.key || run.hold || isBusy() || (run.blockedKey && !manual)) return null;

    const window = run.long;
    if (timedDeadline !== undefined && window?.timedRetry !== timedDeadline) return null;
    const previousProgress = window?.progress;
    let recordingStartedAt: number | undefined;
    const controller = new AbortController();
    const key = run.key;
    run.checking = controller;
    function beginRecording() {
      if (!window || window !== run?.long || window.progress.stage === "recording") return;
      recordingStartedAt = Date.now();
      window.progress = recordCollectionFrame(window.progress);
    }
    if (timedDeadline === undefined) beginRecording();
    const previousEntry = run.currentId ? run.entries.get(run.currentId) : undefined;
    const editorEntry = previousEntry?.phase === "collecting" && previousEntry.editorCollection ? previousEntry : undefined;
    // Until the changed view is confirmed, keep the previous answer in history.
    if (!window && previousEntry?.phase === "solved") run.currentId = null;
    if (window || manual || previousEntry?.phase !== "failed") {
      run.message = window ? collectionMessage(window.progress, window.target)
        : editorEntry ? "正在识别右侧编辑器…" : "正在识别题目…";
    }
    publish(run);

    try {
      const preview = sourcePhotoPreview(photo);
      if (editorEntry) {
        void preview.then(image => {
          const entry = run.entries.get(editorEntry.id);
          if (image && activeRun.current === run && run.checking === controller && !controller.signal.aborted && entry) {
            run.entries.set(entry.id, { ...entry, editorPhoto: image });
            publish(run);
          }
        });
      }
      const review = async (scope: string, conflicts: Conflict[]) => {
        const decisions = await chooseConflicts(scope, conflicts, run.reviews, async pending => {
          const crop = await conflictPhoto(photo, pending.map(c => c.box!));
          if (!crop || controller.signal.aborted) return;
          const part = editorEntry ? "editor-review" : "statement-review";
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
      const path = editorEntry ? "/api/detect?part=editor" : "/api/detect?part=statement" +
        (run.entries.size ? "&locate=1" : "");
      const [value, image] = await Promise.all([analyzeRequest(path, key, photoForm(photo), controller.signal), preview]);
      if (activeRun.current !== run || !run.running || controller.signal.aborted) return null;
      if (editorEntry) {
        run.blockedKey = false;
        return await acceptEditorFrame(run, run.entries.get(editorEntry.id) ?? editorEntry, value, review);
      }
      const recognition = readRecognition(value);
      if (!recognition) throw new Error("未收到有效的题目识别结果。");
      run.blockedKey = false;
      if (recognition.status !== "detected" && recognition.status !== "partial") {
        run.message = recognition.message || "未识别到完整题目。可以靠近题面并手动扫描题面。";
        return recognition.status === "unreadable" ? "unreadable" : "ignored";
      }

      const outcome = await acceptRecognition(run, recognition, manual, attachToCurrent, beginRecording, review);
      const accepted = run.currentId ? run.entries.get(run.currentId) : undefined;
      if (image && outcome === "detected" && accepted && !accepted.statementPhoto) {
        run.entries.set(accepted.id, { ...accepted, statementPhoto: image });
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
      }
      if (window && run.long === window && previousProgress && recordingStartedAt !== undefined) {
        const wasRecording = run.message === collectionMessage(window.progress, window.target);
        // Duplicate or unreadable frames keep the previous page's remaining time.
        const pausedMs = timedDeadline === undefined ? Math.max(0, Date.now() - recordingStartedAt) : 0;
        window.progress = restoreCollectionWindow(previousProgress, pausedMs);
        if (wasRecording) run.message = collectionMessage(window.progress, window.target);
      }
      if (!run.checking) {
        const request = run.pendingCapture;
        run.pendingCapture = undefined;
        if (request) handleCaptureRequest(request);
      }
      publish(run);
    }
  }

  async function acceptEditorFrame(run: Run, entry: ScanEntry, value: unknown, review: Review): Promise<FrameOutcome> {
    if (isObject(value) && (value.status === "unreadable" || value.status === "not_visible")) {
      run.message = typeof value.message === "string" && value.message ? value.message : "本屏未新增编辑器行，可在展示端对照原图。";
      return "unreadable";
    }
    if (!isObject(value) || value.status !== "visible" ||
        typeof value.firstLine !== "number" || !Number.isSafeInteger(value.firstLine) ||
        typeof value.lastLine !== "number" || !Number.isSafeInteger(value.lastLine) || !entry.editorCollection) return "ignored";

    const rows = readEditorRows(value.rows);
    if (!rows?.length) return "ignored";
    const mode = editorModes.find(candidate => candidate === value.mode) ?? "unknown";
    const prior = entry.editorCollection;
    const conflicts = editorConflicts(prior.rows, readLocatedRows(value.rows));
    const accepted = await review(entry.id, conflicts);
    if (activeRun.current !== run || !run.running || run.checking?.signal.aborted || run.currentId !== entry.id) return "ignored";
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
    if (collection === entry.editorCollection) return "ignored";

    run.entries.set(entry.id, { ...entry, editorCollection: collection });
    if (collection.frames !== entry.editorCollection.frames) {
      const progress = startCollectionWindow(collection.frames, Date.now());
      run.long = { entryId: entry.id, target: "editor", progress };
      run.message = collectionMessage(progress, "editor");
    }
    return "detected";
  }

  async function acceptRecognition(run: Run, recognition: Recognition, manual: boolean, attachToCurrent: boolean,
    beginRecording: () => void, review: Review): Promise<FrameOutcome> {
    const current = run.currentId ? run.entries.get(run.currentId) : undefined;
    const hasOpening = !!recognition.identity && !!recognition.title.trim();
    let found = hasOpening ? knownEntry(run, recognition) : undefined;
    const canAttachToCurrent = current && (current.phase === "collecting" || current.needsMore);

    if (attachToCurrent) {
      if (!canAttachToCurrent) return "ignored";
      const samePrintedHeading = !recognition.titleSource && !current.problem.titleSource && sameQuestionHeading(current.problem, recognition);
      if (recognition.kind !== "algorithm" || (hasOpening && current.id !== found?.id && !samePrintedHeading)) {
        run.message = "画面显示了另一道题。请用「手动扫描题面」切换题目。";
        return "ignored";
      }
      found = current;
    } else if (!hasOpening) {
      const accepted = current && canAttachToCurrent
        ? [{ ...current.problem, statement: current.statementTranscript }, ...(run.fragments.get(current.id) ?? [])] : undefined;
      if (accepted && recognition.kind === "algorithm" &&
        (hasFragment(accepted, recognition) || continuesQuestion(accepted, recognition))) {
        found = current;
      } else {
        run.message = accepted
          ? "无法确认这页属于本题。请保留上一页的几行，或点「补拍到本题」。"
          : "请对准题干开头重新扫描，题号可以不入镜。";
        return "ignored";
      }
    }

    if (found?.problem.titleSource === "statement" && hasOpening && recognition.titleSource !== "statement") {
      found = { ...found, problem: { ...found.problem, number: recognition.number, title: recognition.title,
        titleSource: undefined, identity: recognition.identity },
        answer: found.answer && { ...found.answer, title: recognition.title } };
      run.entries.set(found.id, found);
    }

    const entry: ScanEntry = found ?? { id: crypto.randomUUID(), historyId: crypto.randomUUID(), savedAt: Date.now(), historyVersion: 0,
      problem: recognition, phase: "collecting",
      statementTranscript: recognition.kind === "algorithm" ? mergeStatementTranscript("", recognition.statement) : recognition.statement };
    let baseline = entry.statementTranscript;
    if (found && recognition.kind !== "algorithm") {
      const changes = statementConflicts(baseline, recognition.statement, recognition.boxes);
      if (changes.length) {
        const accepted = await review(entry.id, changes);
        if (accepted.size) {
          const revised = applyStatementChoices(baseline, recognition.statement, changes, accepted).current;
          const options = entry.problem.options.map(o => {
            const observed = recognition.options.find(n => n.label === o.label);
            if (!observed || observed.text === o.text) return o;
            const covered = [...accepted].some(c => c.old.includes(o.text) && c.incoming.includes(observed.text));
            return covered ? observed : o;
          });
          run.currentId = entry.id;
          startSolving(run, { ...entry, problem: { ...entry.problem, statement: revised, options }, statementTranscript: revised });
          return "detected";
        }
      }
    }
    if (found?.phase === "collecting" && recognition.kind === "algorithm") {
      const changes = statementConflicts(baseline, recognition.statement, recognition.boxes);
      if (changes.length) {
        const decisions = await review(entry.id, changes);
        if (activeRun.current !== run || !run.running || run.checking?.signal.aborted) return "ignored";
        const result = applyStatementChoices(baseline, recognition.statement, changes, decisions);
        baseline = result.current;
        recognition = { ...recognition, statement: result.frame };
      }
    }
    run.currentId = entry.id;
    if (run.long?.entryId !== entry.id) run.long = undefined;
    const fragments = run.fragments.get(entry.id) ?? [entry.problem];
    const statementTranscript = found ? mergeStatementTranscript(baseline, recognition.statement,
      entry.problem.continuation === "before" && recognition.continuation === "after") : entry.statementTranscript;
    const newTranscript = statementTranscript !== entry.statementTranscript;
    const isNewEvidence = newTranscript || (!recognition.statement.trim() && !hasFragment([entry.problem, ...fragments], recognition));
    const canResume = found?.phase === "failed" && found.needsMore && isNewEvidence;
    if (found && found.phase !== "collecting" && !canResume) {
      run.message = entryMessage(found);
      const problem = !found.problem.number && recognition.number ? { ...found.problem, number: recognition.number } : found.problem;
      if (manual && found.phase === "failed" && recognition.status === "detected") {
        const next = problemFromFullFrame(problem, recognition);
        startSolving(run, { ...found, problem: next, statementTranscript, partialAnswer: false });
      } else if (problem !== found.problem) run.entries.set(found.id, { ...found, problem });
      return "detected";
    }

    if (!found) {
      if (recognition.kind === "algorithm") saveCollection(run, entry, [recognition], 1);
      else solveReadyQuestion(run, entry);
      return "detected";
    }

    if (canResume && recognition.status === "detected") {
      const problem = problemFromFullFrame(entry.problem, recognition);
      saveCollection(run, { ...entry, problem, statementTranscript, phase: "collecting", needsMore: undefined, error: undefined,
        editorCollection: undefined }, [recognition], 1);
      return "detected";
    }

    if (!isNewEvidence) {
      if (!run.long && current?.id !== entry.id) saveCollection(run, entry, fragments, entry.collection?.frames ?? 1);
      if (recognition.status === "detected" && entry.problem.status !== "detected") {
        const updated = run.entries.get(entry.id) ?? entry;
        const problem = problemFromFullFrame(entry.problem, entry.problem);
        run.entries.set(entry.id, { ...updated, problem, collection: updated.collection
          ? { ...updated.collection, missing: [] } : undefined });
      }
      run.message = "当前画面内容已收录，已跳过重复内容。";
      return "detected";
    }

    // Both devices and the solver use the same reconciled transcript.
    beginRecording();
    const complete = entry.problem.status === "detected" || recognition.status === "detected";
    const problem: Recognition = { ...entry.problem, statement: statementTranscript,
      status: complete ? "detected" : "partial", missing: complete ? [] : recognition.missing,
      number: entry.problem.number || recognition.number,
      continuation: complete ? "none" : recognition.continuation };
    const evidence = [...fragments.slice(-7), recognition];
    saveCollection(run, { ...entry, problem, statementTranscript, phase: "collecting", needsMore: undefined,
      error: undefined }, evidence, (entry.collection?.frames ?? 0) + 1);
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
    snapshot, start, stop, resume, pauseDetection, replaceKey, scanFrame, retry, isBusy, isWorkflowBusy,
    tickCollection, finishTimedScan, finishManualScan, finishCurrentCollection, skipEditor, handleCaptureRequest,
  };
}

function finalizeEntryStatement(entry: ScanEntry): ScanEntry {
  if (entry.problem.kind !== "algorithm" || !entry.statementTranscript) return entry;
  const transcript = finalizeStatementTranscript(entry.statementTranscript);
  if (!transcript || transcript === entry.statementTranscript) return entry;
  return { ...entry, statementTranscript: transcript, problem: { ...entry.problem, statement: transcript },
    answer: entry.answer && { ...entry.answer, statement: transcript } };
}

function problemFromFullFrame(previous: Recognition, observed: Recognition): Recognition {
  const keepTemplate = !observed.sections.template && observed.editor?.coverage !== "complete";
  return { ...observed, status: "detected", continuation: "none", missing: [],
    title: previous.title, titleSource: previous.titleSource, identity: previous.identity, number: previous.number || observed.number,
    summary: observed.summary || previous.summary,
    sections: { ...observed.sections, template: keepTemplate ? previous.sections.template : observed.sections.template },
    editor: keepTemplate && previous.editor?.coverage === "complete" ? previous.editor : observed.editor ?? previous.editor,
  };
}

function entryMessage(entry: ScanEntry) {
  if (entry.phase === "collecting") return "请继续向下滚动，尽量保留上一屏的几行。";
  if (entry.phase === "solved") return entry.partialAnswer ? "解题完成。答案基于已收录内容。" : "解题完成。请对准下一题。";
  if (entry.phase === "failed") {
    return entry.needsMore ? "题面仍缺少必要信息。请继续下滑或补拍本题。" : "本次解题未完成。可用已收录题面重新解题。";
  }
  return "正在解题…";
}

function saveCollection(run: Run, entry: ScanEntry, fragments: Recognition[], frames: number) {
  run.fragments.set(entry.id, fragments);
  const { sections, missing } = entry.problem;
  const updated = { ...entry, collection: { frames, sections, missing } };
  run.entries.set(entry.id, updated);
  const progress = startCollectionWindow(frames, Date.now());
  run.long = { entryId: entry.id, progress };
  run.message = collectionMessage(progress);
}

function release(run: Run) {
  run.checking?.abort();
  run.solving?.abort();
}

function knownEntry(run: Run, problem: Recognition) {
  return Array.from(run.entries.values()).reverse().find(entry => {
    const existing = entry.problem;
    const bothNumbered = !!existing.number && !!problem.number;
    if (existing.kind !== problem.kind || (bothNumbered && !sameQuestionNumber(existing.number, problem.number))) return false;
    if (problem.kind !== "algorithm") {
      const sameOptions = existing.options.length === problem.options.length && existing.options.every((o,i) =>
        o.label === problem.options[i].label && questionText(o.text) === questionText(problem.options[i].text));
      if (sameOptions && questionText(existing.statement) === questionText(problem.statement)) return true;
      const stem = (s: string) => questionText(s.split(/(?:^|\n)\s*A[.、:：)）]\s*/u)[0]);
      return bothNumbered && sameQuestionHeading(existing, problem) &&
        (sameOptions || (!!stem(existing.statement) && stem(existing.statement) === stem(problem.statement)));
    }
    const sameTitle = sameQuestionHeading(existing, problem);
    if (bothNumbered) return sameTitle;
    if (!sameTitle && existing.titleSource !== "statement" && problem.titleSource !== "statement") return false;
    const body = questionText(problem.statement);
    if (!body) return false;
    const accepted = [{ ...existing, statement: entry.statementTranscript }, ...(run.fragments.get(entry.id) ?? [])];
    if (accepted.some(fragment => questionText(fragment.statement) === body)) return true;
    // A shared title or introductory line can occur on two different unnumbered questions.
    if (existing.status === "detected" && problem.status === "detected") return false;
    if (hasFragment(accepted, problem)) return true;
    if (entry.id !== run.currentId || (entry.phase !== "collecting" && !entry.needsMore)) return false;
    if (accepted.some(fragment => !!fragment.statement.trim() && hasFragment([problem], fragment))) return true;
    return (problem.continuation === "before" || problem.continuation === "both") &&
      ((sameTitle && !existing.titleSource && !problem.titleSource) || continuesQuestion(accepted, problem));
  });
}

function questionText(value: string) {
  return value.normalize("NFKC").replace(/\s+/g, "");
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

function readRecognition(value: unknown): Recognition | null {
  if (!isObject(value) || !["detected", "partial", "unreadable", "not_algorithm"].includes(String(value.status)) ||
    !["number", "title", "identity", "statement", "summary", "message"].every(key => typeof value[key] === "string") ||
    (value.status === "detected" && !(value.title && value.identity && value.statement))) return null;
  const kind = value.kind ?? "algorithm";
  if (kind !== "algorithm" && (!isChoiceKind(kind) || (value.status === "detected" &&
    (!isOptions(value.options) || value.options.length < 2)))) return null;
  const observed = isObject(value.sections) ? value.sections : {};
  const sections = Object.fromEntries(questionSections.map(section =>
    [section, typeof observed[section] === "string" ? observed[section] : ""])) as QuestionSections;
  if (value.status === "partial" && (kind !== "algorithm" || (!value.statement && !Object.values(sections).some(Boolean)))) return null;
  const missing = Array.isArray(value.missing) ? value.missing.filter((item): item is string => typeof item === "string" && !!item.trim()) : [];
  const continuation = ["none", "before", "after", "both", "unknown"].includes(String(value.continuation))
    ? value.continuation : "unknown";
  const editor = isObject(value.editor) ? readEditor(value.editor.mode, value.editor.coverage) : undefined;
  return { ...value, kind, options: isOptions(value.options) ? value.options : [], sections, missing, continuation, editor,
    explicitlyAttached: undefined } as Recognition;
}
