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
import { finalizeStatementTranscript, mergeStatementTranscript, questionSections } from "./question-collection";
import type { QuestionSections } from "./question-collection";
import { collectionMessage, collectionProgress } from "./long-scan";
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
  announced: Set<string>;
  reviews: Map<string, string>;
  checking: AbortController | null;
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
    if (run.running && !run.hold && (collecting || failed || !current || current.phase === "solved")) {
      const target = collecting?.editorCollection || failed?.problem.kind === "algorithm" ? "editor" : "statement";
      const entryId = collecting?.id ?? failed?.id;
      const canAdvance = !!failed || !!collecting && (collecting.problem.kind === "algorithm" || hasChoiceInput(collecting.problem));
      if (run.captureControl?.entryId !== entryId || run.captureControl?.target !== target || run.captureControl?.canAdvance !== canAdvance) {
        run.captureControl = { id: crypto.randomUUID(), scanId: crypto.randomUUID(), entryId, target, canAdvance };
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
      long: run.running && collecting ? collectionProgress(collecting.editorCollection?.frames ?? collecting.collection?.frames ?? 0, !!run.checking) : null,
      hold: run.hold,
      captureControl: control && { id: control.id, target: control.target, scanId: control.scanId, canAdvance: control.canAdvance },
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
    const saved = finalizeEntryStatement(entry);
    run.entries.set(entry.id, entry.phase === "solving"
      ? { ...saved, phase: "failed", error: "已切换到下一题，本次解题已停止。" } : saved);
    run.currentId = null;
    run.hold = undefined;
    run.captureControl = undefined;
    run.pendingCapture = undefined;
    run.manualCapture = undefined;
    run.reviews.clear();
    run.message = run.blockedKey ? "请设置 OpenAI 密钥后继续。" : "已切换到下一题，请对准新题的题干。";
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

  function start(key: string) {
    if (activeRun.current?.running || isBusy()) return;
    const prior = activeRun.current;
    const run: Run = {
      startedAt: new Date(), running: true, key, keyRevision: 0, blockedKey: false,
      currentId: null, entries: new Map(), archived: new Map(), announced: new Set(), reviews: new Map(), checking: null, solving: null,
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
      if (run.running) run.hold = { id: crypto.randomUUID() };
      run.message = run.running ? entryMessage({ ...latest, phase: "solved" }) : "扫描已结束。";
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
    if (run?.key && !run.blockedKey && entry?.phase === "failed" && (!run.running || entry.id === run.currentId) && !isBusy()) {
      startSolving(run, entry);
    }
  }

  function beginEditor(run: Run, entry: ScanEntry) {
    const collection = entry.editorCollection ?? startEditorCollection();
    run.entries.set(entry.id, { ...finalizeEntryStatement(entry), phase: "collecting", error: undefined, needsMore: undefined,
      partialAnswer: entry.problem.status !== "detected", editorCollection: collection });
    run.message = collectionMessage(collectionProgress(collection.frames), "editor");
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
    if (entry.problem.kind !== "algorithm") {
      if (!hasChoiceInput(entry.problem)) {
        run.message = "请继续收录题干和全部选项，再点「开始解题」。";
        publish(run);
        return;
      }
      solveReadyQuestion(run, entry);
      return;
    }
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
    if (request.action === "next_question") {
      nextQuestion(request.id);
      return;
    }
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

  async function scanFrame(photo: Blob, manual: boolean, expectedEntryId?: string | null): Promise<FrameOutcome | null> {
    const run = activeRun.current;
    if (!run?.running || !run.key || run.hold || isBusy() || (run.blockedKey && !manual) ||
      (expectedEntryId !== undefined && run.currentId !== expectedEntryId)) return null;

    const controller = new AbortController();
    const key = run.key;
    run.checking = controller;
    const previousEntry = run.currentId ? run.entries.get(run.currentId) : undefined;
    const editorEntry = previousEntry?.phase === "collecting" && previousEntry.editorCollection ? previousEntry : undefined;
    if (manual || previousEntry?.phase !== "failed") {
      run.message = editorEntry ? "正在收录编辑器新画面…" : previousEntry ? "正在收录本题新画面…" : "正在识别题目…";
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
      const path = editorEntry ? "/api/detect?part=editor" : previousEntry
        ? "/api/detect?part=statement&locate=1&current=" + previousEntry.problem.kind
        : "/api/detect?part=statement&collect=1";
      const [value, image] = await Promise.all([analyzeRequest(path, key, photoForm(photo), controller.signal), preview]);
      if (activeRun.current !== run || !run.running || controller.signal.aborted) return null;
      if (editorEntry) {
        run.blockedKey = false;
        return await acceptEditorFrame(run, run.entries.get(editorEntry.id) ?? editorEntry, value, review);
      }
      const recognition = readRecognition(value, previousEntry?.problem.kind);
      if (!recognition) throw new Error("未收到有效的题目识别结果。");
      run.blockedKey = false;
      if (recognition.status !== "detected" && recognition.status !== "partial") {
        run.message = previousEntry ? "本帧没有读到新的题面，继续收录本题。"
          : recognition.message || "未识别到完整题目。可以靠近题面并手动扫描题面。";
        return recognition.status === "unreadable" ? "unreadable" : "ignored";
      }

      const outcome = await acceptRecognition(run, recognition, review);
      if (activeRun.current !== run || run.checking !== controller || controller.signal.aborted) return null;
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
      run.message = collectionMessage(collectionProgress(collection.frames), "editor");
    }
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
    const newTitle = previous.titleSource === "statement" && frame.title.trim() && !frame.titleSource;
    const number = previous.number || frame.number;
    const changed = statement !== entry.statementTranscript || options !== previous.options || newTitle ||
      number !== previous.number || (complete && previous.status !== "detected") ||
      questionSections.some(key => sections[key] !== previous.sections[key]);
    if (!changed) {
      run.message = entry.phase === "failed" ? entryMessage(entry) : "本屏已收录，继续翻页即可。";
      return "detected";
    }
    const problem: Recognition = { ...previous, number, statement, sections, options,
      title: newTitle ? frame.title : previous.title, titleSource: newTitle ? undefined : previous.titleSource,
      status: complete ? "detected" : "partial", continuation: complete ? "none" : frame.continuation,
      missing: complete ? [] : frame.missing };
    saveCollection(run, { ...entry, problem, statementTranscript: statement, phase: "collecting",
      error: undefined, needsMore: undefined, editorCollection: undefined }, (entry.collection?.frames ?? 1) + 1);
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
    snapshot, start, stop, resume, nextQuestion, pauseDetection, replaceKey, scanFrame, retry, isBusy, isWorkflowBusy,
    finishManualScan, finishCurrentCollection, skipEditor, handleCaptureRequest,
  };
}

function finalizeEntryStatement(entry: ScanEntry): ScanEntry {
  if (entry.problem.kind !== "algorithm" || !entry.statementTranscript) return entry;
  const transcript = finalizeStatementTranscript(entry.statementTranscript);
  if (!transcript || transcript === entry.statementTranscript) return entry;
  return { ...entry, statementTranscript: transcript, problem: { ...entry.problem, statement: transcript },
    answer: entry.answer && { ...entry.answer, statement: transcript } };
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
  if (entry.phase === "collecting") return "正在收录本题，可以继续翻页。";
  if (entry.phase === "solved") return entry.partialAnswer ? "解题完成。答案基于已收录内容，点「下一题」切换。" : "解题完成。点「下一题」切换。";
  if (entry.phase === "failed") {
    return entry.needsMore ? "题面仍缺少必要信息。请继续下滑或补拍本题。" : "本次解题未完成。可用已收录题面重新解题。";
  }
  return "正在解题…";
}

function saveCollection(run: Run, entry: ScanEntry, frames: number) {
  const { sections, missing } = entry.problem;
  const updated = { ...entry, collection: { frames, sections, missing } };
  run.entries.set(entry.id, updated);
  run.message = collectionMessage(collectionProgress(frames));
}

function release(run: Run) {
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
