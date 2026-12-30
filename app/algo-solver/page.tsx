"use client";

import { useEffect, useEffectEvent, useRef, useState, useSyncExternalStore } from "react";
import type { ChangeEvent, FormEvent } from "react";
import {
  ArrowRight, Camera, Check, CircleAlert, Clipboard, CodeXml, Download, History, ImagePlus,
  KeyRound, LoaderCircle, Monitor, ScanLine, Terminal, Volume2, X,
} from "lucide-react";
import BackToHome from "../back-to-home";
import { normalizePhoto } from "../camera";
import { sourcePhotoPreview } from "../source-photo";
import Scanner, { enterScannerFullscreen, leaveScannerFullscreen } from "../scanner";
import AnalysisButton from "../code-analysis";
import ReadCodeResult from "../read-code-result";
import CaptureControls from "../capture-controls";
import { maxReadFrames } from "../document-capture";
import "./modes.css";
import CodeLineReader from "../code-line-reader";
import CapturePanes from "../capture-panes";
import AnswerPanel from "../display/answer-panel";
import HistoryDialog, { HistoryButton } from "../history-dialog";
import { historyFromEntry, savePhotoHistory, saveScanHistory, type HistoryRecord } from "../scan-history";
import { downloadBlob } from "../download-blob";
import { editorLabels } from "../editor-template";
import { ShareDisplayDialog, useDisplayShare } from "../display-share";
import { isChoiceKind, solvePhoto, useScanSession } from "../scan-session";
import type { Answer, ScanEntry, ScanMode, ScanVoiceEvent } from "../scan-session";
import { ScanVoice, supportsScanVoice, synthesizeMandarin } from "../scan-voice";
import type { SpokenCodeLine } from "../scan-voice";

type View = "home" | "scanner" | "photo" | "images" | "answer";

const apiKeyStorage = "algorithm-camera-openai-key";
const apiKeyPattern = /^sk-[\w-]{8,512}$/;
const questionTypeLabels = { algorithm: "算法题", single_choice: "单选题", multiple_choice: "多选题" };
const collectionSectionLabels = new Map([
  ["description", "题干"], ["input", "输入说明"], ["output", "输出说明"],
  ["examples", "样例"], ["constraints", "约束"], ["template", "代码模板"],
]);

// Voice capabilities are only available after hydration.
const subscribeToCapabilities = () => () => {};

export default function AlgoSolver() {
  const imageInput = useRef<HTMLInputElement>(null);
  const codeInput = useRef<HTMLInputElement>(null);
  const [mode, setMode] = useState<ScanMode>("solve");
  const readingCode = mode === "read";
  const keyDialog = useRef<HTMLDialogElement>(null);
  const voiceDialog = useRef<HTMLDialogElement>(null);
  const displayDialog = useRef<HTMLDialogElement>(null);
  const archiveDialog = useRef<HTMLDialogElement>(null);
  const keyInput = useRef<HTMLInputElement>(null);
  const afterKey = useRef<(() => void) | null>(null);
  const responseRequest = useRef<AbortController | null>(null);
  const sessionKey = useRef("");
  const answerHeading = useRef<HTMLHeadingElement>(null);
  const rightPane = useRef<HTMLElement>(null);
  const photoId = useRef("");
  const voice = useRef<ScanVoice | null>(null);
  const [view, setView] = useState<View>("home");
  const [keySet, setKeySet] = useState(false);
  const [temporaryKey, setTemporaryKey] = useState(false);
  const [keyError, setKeyError] = useState("");
  const [imageBusy, setImageBusy] = useState(false);
  const [selection, setSelection] = useState<{ photo: Blob; url: string } | null>(null);
  const photo = selection?.photo;
  const photoUrl = selection?.url;
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [openedAnswerId, setOpenedAnswerId] = useState("photo-answer");
  const [busy, setBusy] = useState(false);
  const [photoError, setPhotoError] = useState("");
  const [solveError, setSolveError] = useState("");
  const [notice, setNotice] = useState("");
  const [historySelection, selectHistory] = useState<string | null>(null);
  function setHistorySelection(id: string | null) {
    setNotice("");
    selectHistory(id);
  }
  const [exporting, setExporting] = useState(false);
  const [pdfError, setPdfError] = useState("");
  const voiceAvailable = useSyncExternalStore(subscribeToCapabilities, supportsScanVoice, () => false);
  const [voiceEnabled, setVoiceEnabled] = useState(true);
  const [voiceMessage, setVoiceMessage] = useState("");
  const [voiceBusy, setVoiceBusy] = useState(false);
  const [activeCodeLine, setActiveCodeLine] = useState<SpokenCodeLine | null>(null);
  const scan = useScanSession(narrateScan, () => voice.current?.isBusy() ?? false, () => {
    voice.current?.stop();
    setSelection(null);
    setPhotoError("");
    setHistorySelection(null);
  });
  const session = scan.snapshot;
  const currentEntry = session.entries.find(entry => entry.id === session.currentId);
  const readFull = readingCode && (currentEntry?.frameCount ?? 0) >= maxReadFrames;
  const scanningEditor = readingCode || session.captureControl?.target === "editor";
  const liveScanMessage = session.startedAt ? session.message : readingCode ? "看题 · 等待开始收录代码。" : "等待开始扫描。";
  const sharing = useDisplayShare(currentEntry, {
    message: liveScanMessage, readingCode: readingCode || undefined,
    collection: session.long,
    missing: currentEntry?.phase === "collecting" && !scanningEditor ? currentEntry.collection?.missing ?? [] : [],
    collectionTarget: session.running && currentEntry?.phase === "collecting" ? scanningEditor ? "editor" : "statement" : undefined,
    partialAnswer: !!currentEntry?.partialAnswer,
    hold: session.hold,
    nextQuestionId: session.running ? currentEntry?.historyId : undefined,
    captureControl: session.autoPaused ? undefined : session.captureControl,
    captureBlocked: session.autoPaused || undefined,
  }, scan.resume, scan.handleCaptureRequest, session.entries);
  const viewedEntry = historySelection ? session.entries.find(entry => entry.id === historySelection) : currentEntry;
  const ended = !!session.startedAt && !session.running;
  const workflowBusy = !!session.pending || voiceBusy;
  const actionsLocked = workflowBusy || session.detectBusy;
  const workflowMessage = voiceBusy
    ? session.running ? "正在播放 AI 语音，扫描已暂停。" : "正在播放 AI 语音。"
    : readingCode ? "正在解析代码，扫描已暂停。" : session.running ? "正在解题，扫描已暂停。" : "正在完成已识别的题目。";
  const split = !sharing.paired && (!!viewedEntry || ended);
  const showingHeldAnswer = !!session.hold || !!historySelection || ended;
  const focusedEntry = split && viewedEntry && !isChoiceKind(viewedEntry.problem.kind) &&
    (viewedEntry.phase === "solving" || (viewedEntry.phase === "solved" && showingHeldAnswer)) ? viewedEntry : undefined;
  const focusedAnswer = focusedEntry?.answer;
  const solvedEntries = session.entries.filter(entry => entry.phase === "solved" && entry.answer);
  const sessionHistory = ended ? solvedEntries : solvedEntries.filter(entry => entry.id !== session.currentId);

  const holdId = session.hold?.id;
  const appendCode = holdId && currentEntry?.readingCode ? () => scan.appendCode(holdId) : undefined;

  function switchQuestion() {
    if (currentEntry) scan.nextQuestion(currentEntry.historyId);
  }

  const syncStoredKey = useEffectEvent((stored: string | null) => {
    const key = stored && apiKeyPattern.test(stored) ? stored : "";
    setActiveKey(key);
    setTemporaryKey(false);
  });

  useEffect(() => {
    function readSavedKey() {
      try { syncStoredKey(window.localStorage.getItem(apiKeyStorage)); }
      catch { /* A restricted browser can still use a temporary key. */ }
    }
    function onStorage(event: StorageEvent) {
      if (event.key === apiKeyStorage || event.key === null) readSavedKey();
    }
    readSavedKey();
    window.addEventListener("storage", onStorage);
    return () => window.removeEventListener("storage", onStorage);
  }, []);

  useEffect(() => () => {
    responseRequest.current?.abort();
    voice.current?.stop();
    leaveScannerFullscreen();
  }, []);

  useEffect(() => () => {
    if (photoUrl) URL.revokeObjectURL(photoUrl);
  }, [photoUrl]);

  useEffect(() => {
    window.scrollTo(0, 0);
    if (view === "answer") answerHeading.current?.focus({ preventScroll: true });
  }, [view]);

  useEffect(() => {
    rightPane.current?.scrollTo(0, 0);
  }, [viewedEntry?.id, historySelection]);

  function scanVoice() {
    return voice.current ??= new ScanVoice(setVoiceMessage, setVoiceBusy, setActiveCodeLine,
      (text, signal) => synthesizeMandarin(text, sessionKey.current, signal));
  }

  function toggleVoice() {
    if (!voiceAvailable || scan.isBusy()) return;
    const enabled = !voiceEnabled;
    setVoiceEnabled(enabled);
    scanVoice().setEnabled(enabled);
    if (enabled) scanVoice().prime();
  }

  function testVoice() {
    if (!voiceAvailable) return;
    if (scan.isBusy()) {
      if (voice.current?.isBusy() && voiceMessage) voice.current.test();
      return;
    }
    if (!sessionKey.current) {
      voiceDialog.current?.close();
      showKeyDialog(testVoice);
      return;
    }
    if (!voiceEnabled) {
      setVoiceEnabled(true);
      scanVoice().setEnabled(true);
    }
    scanVoice().test();
  }

  function narrateScan(event: ScanVoiceEvent) {
    if (event.type === "recognized") voice.current?.recognized(event.question);
    else voice.current?.solved(event.question, event.answer, false, event.entryId);
  }

  function readAnswerLine(entryId: string, result: Answer | undefined, line: number) {
    if (!voiceAvailable || !result || isChoiceKind(result.kind)) return;
    if (!sessionKey.current) { showKeyDialog(() => readAnswerLine(entryId, result, line)); return; }
    scan.pauseDetection();
    scanVoice().readCodeLine(entryId, result.code, line);
  }

  function showArchive() {
    archiveDialog.current?.showModal();
  }

  function clearAnalysis() {
    setAnswer(null);
    setSolveError("");
    setNotice("");
  }

  function openScanner(nextMode: ScanMode) {
    if (scan.isBusy()) return;
    scan.reset();
    setMode(nextMode);
    setHistorySelection(null);
    enterScannerFullscreen();
    clearAnalysis();
    setSelection(null);
    setPhotoError("");
    setView("scanner");
  }

  function goHome() {
    if (scan.isWorkflowBusy()) return;
    scan.stop();
    scan.reset();
    setMode("solve");
    setHistorySelection(null);
    const ongoing = responseRequest.current;
    responseRequest.current = null;
    ongoing?.abort();
    setBusy(false);
    clearAnalysis();
    setSelection(null);
    setPhotoError("");
    leaveScannerFullscreen();
    setView("home");
  }

  function startScannerSession() {
    if (scan.isBusy()) return;
    if (!sessionKey.current) { showKeyDialog(startScannerSession); return; }
    if (voiceAvailable && !readingCode) scanVoice().prime();
    setVoiceMessage("");
    setHistorySelection(null);
    setPdfError("");
    setNotice("");
    scan.start(sessionKey.current, mode);
  }

  function openScanHistory(entry: ScanEntry) {
    if (!entry.answer || scan.isBusy()) return;
    setHistorySelection(entry.id);
    if (!entry.readingCode && voiceAvailable && voiceEnabled) scanVoice().replay(entry.problem, entry.answer, entry.id);
  }

  function openSavedAnswer(record: HistoryRecord) {
    if (scan.isBusy()) return;
    const result: Answer = { ...record, status: "solved", message: record.message ?? "", options: record.options?.slice(), selectedOptions: record.selectedOptions?.slice() };
    const entryId = `saved:${record.id}`;
    openAnswer(result, entryId);
    if (!result.readingCode && voiceEnabled && voiceAvailable) {
      const number = result.title.match(/^\s*#?(\d+)\s*(?:[.、:：-]|$)/u)?.[1] ?? "";
      const replay = () => scanVoice().replay({ number, title: result.title }, result, entryId);
      if (sessionKey.current) replay();
      else showKeyDialog(replay);
    }
  }

  function openAnswer(result: Answer, entryId = "photo-answer") {
    leaveScannerFullscreen();
    setAnswer(result);
    setMode(result.readingCode ? "read" : "solve");
    setOpenedAnswerId(entryId);
    setVoiceMessage("");
    setNotice("");
    setView("answer");
  }

  async function selectPhoto(event: ChangeEvent<HTMLInputElement>, codeImage = false) {
    const file = event.currentTarget.files?.[0];
    event.currentTarget.value = "";
    if (!file) return;
    setPhotoError("");
    setImageBusy(true);
    try {
      const normalized = await normalizePhoto(file, codeImage);
      setSelection({ photo: normalized, url: URL.createObjectURL(normalized) });
      photoId.current = crypto.randomUUID();
      clearAnalysis();
      setMode(codeImage ? "read" : "solve");
      setView(codeImage ? "images" : "photo");
    } catch (error) {
      setPhotoError(error instanceof Error ? error.message : "无法读取这张照片。");
    } finally {
      setImageBusy(false);
    }
  }

  async function addPhoto(frame: Blob) {
    if (!sessionKey.current) { showKeyDialog(() => void addPhoto(frame)); return; }
    if (scan.isBusy()) return;
    if (!session.running) scan.start(sessionKey.current, "read", true);
    const result = await scan.addCodeImage(frame);
    if (result === "detected") {
      setSelection(current => current?.photo === frame ? null : current);
    }
  }

  function showKeyDialog(onApply: (() => void) | null = null) {
    afterKey.current = onApply;
    setKeyError("");
    keyDialog.current?.showModal();
    keyInput.current?.focus();
  }

  function setActiveKey(key: string) {
    if (sessionKey.current === key) return;
    sessionKey.current = key;
    setKeySet(!!key);
    scan.replaceKey(key);
  }

  function clearKey() {
    setActiveKey("");
    setTemporaryKey(false);
    try { window.localStorage.removeItem(apiKeyStorage); }
    catch {
      setKeyError("浏览器未能清除已保存的密钥。请在浏览器设置里清除此网站的数据。");
      return;
    }
    keyDialog.current?.close();
  }

  function applyKey(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const value = keyInput.current?.value.trim() ?? "";
    if (!apiKeyPattern.test(value)) {
      setKeyError("请输入有效的 OpenAI Platform API 密钥。");
      return;
    }
    const next = afterKey.current;
    afterKey.current = null;
    try {
      window.localStorage.setItem(apiKeyStorage, value);
      setTemporaryKey(false);
    } catch {
      setTemporaryKey(true);
    }
    setActiveKey(value);
    keyDialog.current?.close();
    next?.();
  }

  async function analyze(frame: Blob) {
    if (responseRequest.current) return;
    if (!sessionKey.current) { showKeyDialog(() => { void analyze(frame); }); return; }

    const controller = new AbortController();
    responseRequest.current = controller;
    setBusy(true);
    clearAnalysis();
    const savedAt = Date.now();
    const id = photoId.current;
    const preview = sourcePhotoPreview(frame);
    const collected: HistoryRecord = { id, savedAt, phase: "collecting", title: "照片题目", number: "",
      statement: "", summary: "", approach: "", complexity: "", code: "" };
    void preview.then(statementPhoto => saveScanHistory({ ...collected, statementPhoto }, savedAt));
    try {
      const body = await solvePhoto(frame, sessionKey.current, controller.signal);
      if (responseRequest.current !== controller || controller.signal.aborted) return;
      setAnswer(body);
      void preview.then(image => savePhotoHistory(body, id, image, savedAt + 1));
    } catch (error) {
      if (responseRequest.current !== controller) return;
      void preview.then(statementPhoto => saveScanHistory({ ...collected, phase: "failed", statementPhoto }, savedAt + 1));
      if (controller.signal.aborted) setNotice("已取消分析。");
      else setSolveError(error instanceof Error ? error.message : "分析失败，请重试。");
    } finally {
      if (responseRequest.current === controller) {
        responseRequest.current = null;
        setBusy(false);
      }
    }
  }

  async function copyCode(code: string) {
    try {
      await navigator.clipboard.writeText(code);
      setNotice("Python 代码已复制。");
    } catch { setNotice("无法访问剪贴板，可长按选中代码或下载解答。"); }
  }

  async function downloadAnswer() {
    if (answer?.status !== "solved") return;
    if (answer.readingCode) {
      try { (await import("../session-pdf")).downloadReadCodeMarkdown(answer); }
      catch { setNotice("无法下载解析，请重试。"); }
      return;
    }
    const resultSection = isChoiceKind(answer.kind)
      ? `## 选项\n\n${(answer.options ?? []).map(option => `${option.label}. ${option.text}`).join("\n")}\n\n## 正确答案\n\n${answer.selectedOptions?.join("、") ?? ""}\n`
      : `${answer.complexity}\n\n${editorLabels(answer.editor, answer.code).map(label => "- " + label + "\n").join("")}\n\`\`\`python\n${answer.code}\n\`\`\`\n`;
    const markdown = `# ${answer.title}\n\n## 识别题面\n\n${answer.statement}\n\n## 摘要\n\n${answer.summary}\n\n## 解题思路\n\n${answer.approach}\n\n${resultSection}`;
    const name = answer.title.replace(/[\\/:*?"<>|]/g, "-").slice(0, 75) || "题目解答";
    downloadBlob(new Blob([markdown], { type: "text/markdown;charset=utf-8" }), `${name}.md`);
  }

  async function downloadSession() {
    if (!ended || !session.entries.length || exporting) return;
    setExporting(true);
    setPdfError("");
    try {
      const { downloadHistoryPdf } = await import("../session-pdf");
      await downloadHistoryPdf(session.entries.map(historyFromEntry));
    } catch {
      setPdfError("无法生成 PDF，请重试。");
    } finally {
      setExporting(false);
    }
  }

  const solved = answer?.status === "solved" ? answer : null;
  const failure = solveError || (answer && !solved && (answer.message || "没能识别完整题目。请拍清题干和全部选项或样例。")) || "";
  return (
    <>
      {view === "scanner" ? (
        <main className="scan-workspace" data-split={split && !focusedEntry}>
          <div className="scan-camera-pane" hidden={!!focusedEntry}>
            <Scanner readingCode={readingCode} onAppendCode={appendCode} enabled={!ended} running={session.running} split={split} detectBusy={session.detectBusy}
              autoPaused={session.autoPaused} keyRevision={session.keyRevision} holding={!!session.hold}
              questionId={session.currentId} onNextQuestion={switchQuestion}
              collecting={currentEntry?.phase === "collecting"}
              choiceCapture={isChoiceKind(currentEntry?.problem.kind)}
              editorCapture={scanningEditor} editorHasFrames={!!(currentEntry?.frameCount || currentEntry?.editorCollection?.frames)}
              failed={currentEntry?.phase === "failed"} control={session.captureControl} onClick={scan.click}
              workflowBusy={workflowBusy} workflowMessage={workflowMessage}
              voiceAvailable={voiceAvailable && !readingCode} voiceEnabled={voiceEnabled} voiceMessage={readingCode ? "" : voiceMessage}
              onConfigureVoice={() => voiceDialog.current?.showModal()} onTestVoice={testVoice}
              onConnectDisplay={() => displayDialog.current?.showModal()} displayConnected={sharing.paired}
              onOpenHistory={showArchive}
              message={readingCode && !session.startedAt ? "无需行号。收录的画面会发给 OpenAI 识别和联想解析。" : sharing.paired ? liveScanMessage : session.message}
              manualCapture={session.manualCapture} onManualScanFinished={scan.finishManualScan}
              onFrame={scan.scanFrame} onStart={startScannerSession} onStop={scan.stop}
              onExit={goHome} onConfigureKey={() => showKeyDialog()} />
          </div>
          {focusedEntry && (
            <section className="scan-full-answer" aria-label={readingCode ? "本场代码解析" : "本场算法题解答"}>
              <header className="scan-answer-toolbar">
                <h1 title={focusedEntry.problem.title}>{focusedEntry.problem.title}</h1>
                <HistoryButton onClick={showArchive} />
                {sessionHistory.length > 0 && (
                  <select aria-label="本场历史题目" value={historySelection ?? ""} disabled={actionsLocked}
                    onChange={event => {
                      const entry = sessionHistory.find(item => item.id === event.target.value);
                      if (entry) openScanHistory(entry);
                      else setHistorySelection(null);
                    }}>
                    <option value="">{historySelection ? "返回当前题目" : "本场回看"}</option>
                    {sessionHistory.map(entry => <option key={entry.id} value={entry.id}>{entry.problem.title}</option>)}
                  </select>
                )}
                {appendCode && !historySelection && <button type="button" className="button secondary compact"
                  onClick={appendCode}>继续加录</button>}
                {session.running && currentEntry && !historySelection && <button type="button" className="button primary compact"
                  onClick={switchQuestion}>下一题</button>}
                {session.running && historySelection && <button type="button" className="button primary compact"
                  onClick={() => setHistorySelection(null)}>返回扫描</button>}
                {session.running && <button type="button" className="button secondary compact" onClick={scan.stop}>结束扫描</button>}
                {ended && <>
                  <button type="button" className="button primary compact" disabled={actionsLocked} onClick={() => {
                    if (window.matchMedia("(orientation: landscape)").matches) startScannerSession();
                    else setNotice("请横屏后开始扫描。");
                  }}>开始扫描</button>
                  <button type="button" className="button secondary compact" disabled={!session.entries.length || exporting}
                    onClick={downloadSession}>{exporting ? "正在生成 PDF" : "下载本场 PDF"}</button>
                </>}
                <button type="button" className="icon-button" aria-label="连接展示屏" title="连接展示屏"
                  onClick={() => displayDialog.current?.showModal()}><Monitor size={18} /></button>
                {voiceAvailable && !readingCode && <button type="button" className="icon-button" aria-label="语音设置" title="语音设置"
                  onClick={() => voiceDialog.current?.showModal()}><Volume2 size={18} /></button>}
                <button type="button" className="icon-button" aria-label="设置 API 密钥" title="设置 API 密钥" disabled={actionsLocked}
                  onClick={() => showKeyDialog()}><KeyRound size={18} /></button>
                <button type="button" className="icon-button" aria-label="退出扫描" title="退出扫描" disabled={workflowBusy}
                  onClick={goHome}><X size={18} /></button>
                {pdfError && <span role="alert">{pdfError}</span>}
                {notice && <span role="status">{notice}</span>}
              </header>
              {focusedAnswer?.readingCode ? (
                <ReadCodeResult key={focusedEntry.id} code={focusedAnswer.code} firstLine={focusedAnswer.firstLine}
                  analysis={{ ...focusedAnswer, readFrames: focusedEntry.readFrames }} />
              ) : focusedAnswer ? (
                <AnswerPanel key={focusedEntry.id} code={focusedAnswer.code} analysis={focusedAnswer} notice={focusedAnswer.message || undefined}
                  onCopy={() => copyCode(focusedAnswer.code)}
                  activeLine={activeCodeLine?.entryId === focusedEntry.id ? activeCodeLine.number : null}
                  onReadLine={voiceAvailable ? line => readAnswerLine(focusedEntry.id, focusedAnswer, line) : undefined} />
              ) : <p className="scan-answer-wait" role="status"><LoaderCircle className="spinner" size={20} />{readingCode ? `正在联想拼接 ${focusedEntry.frameCount} 屏并解析…` : "正在解题…"}</p>}
            </section>
          )}
          {split && !focusedEntry && (
            <aside className="scan-answer-pane" ref={rightPane} aria-label={readingCode ? "代码收录与历史记录" : "解题与历史记录"}>
              <div className="scan-pane-top">
                <div><span className="scan-pane-label">{historySelection ? "历史题目" : "当前题目"}</span>
                  <h2>{viewedEntry?.problem.title ?? "本场扫描"}</h2>
                </div>
                {historySelection && <button type="button" className="button secondary compact" disabled={workflowBusy}
                  onClick={() => { if (!scan.isWorkflowBusy()) setHistorySelection(null); }}>返回当前题目</button>}
              </div>
              <details className="history scan-history">
                <summary><History size={18} />本场回看 <span>{sessionHistory.length}</span></summary>
                {sessionHistory.length ? (
                  <ul>{sessionHistory.map(entry => (
                    <li key={entry.id}>
                      <button type="button" aria-current={historySelection === entry.id ? "true" : undefined}
                        disabled={actionsLocked} onClick={() => openScanHistory(entry)}>
                        <span>{entry.problem.title}</span>
                        <span className="history-kind">{entry.readingCode ? "代码解析" : questionTypeLabels[entry.problem.kind ?? "algorithm"]}</span>
                      </button>
                    </li>
                  ))}</ul>
                ) : <p>切换题目后，可在这里回看已完成的内容。</p>}
              </details>
              {ended && (
                <div className="scan-export">
                  <div><strong>扫描已结束</strong><p>{readingCode ? `本场已解析 ${solvedEntries.length} 段代码。` : session.pending ? `还有 ${session.pending} 道已识别题目正在解答。` : `本场已解答 ${solvedEntries.length} 道题。`}</p></div>
                  <button type="button" className="button primary compact" onClick={downloadSession}
                    disabled={!session.entries.length || exporting}>
                    {exporting ? <LoaderCircle className="spinner" size={17} /> : <Download size={17} />}
                    {exporting ? "正在生成 PDF" : "下载本场 PDF"}
                  </button>
                </div>
              )}
              {pdfError && <p className="message error" role="alert"><CircleAlert size={17} />{pdfError}</p>}
              {viewedEntry && (
                <article className="scan-problem" aria-busy={viewedEntry.phase === "solving"}>
                  {viewedEntry.phase === "solved" && viewedEntry.answer ? (
                    <AnswerContent key={viewedEntry.id} answer={viewedEntry.answer} onCopy={copyCode}
                      activeLine={activeCodeLine?.entryId === viewedEntry.id ? activeCodeLine.number : null}
                      onReadLine={voiceAvailable ? line => readAnswerLine(viewedEntry.id, viewedEntry.answer, line) : undefined} />
                  ) : (
                    <>
                      {viewedEntry.phase === "collecting" && !scanningEditor && (
                        <CollectionProgress collection={viewedEntry.collection} running={session.running} />
                      )}
                      {viewedEntry.problem.kind === "algorithm" ? (
                        <div className="local-capture-panes">
                          <CapturePanes key={viewedEntry.id} readingCode={viewedEntry.readingCode} firstLine={viewedEntry.firstLine} statement={viewedEntry.statementTranscript}
                            readFrames={viewedEntry.readFrames} frameCount={viewedEntry.frameCount} unnumbered={viewedEntry.unnumbered} separatePages={viewedEntry.separatePages}
                            statementPhoto={viewedEntry.statementPhoto} editorPhoto={viewedEntry.editorPhoto}
                            rows={viewedEntry.editorCollection?.rows}
                            collectingEditor={viewedEntry.phase === "collecting" && scanningEditor} />
                        </div>
                      )
                        : viewedEntry.statementTranscript && <p className="preserve-lines">{viewedEntry.statementTranscript}</p>}
                      {viewedEntry.phase === "failed" ? (
                        <>
                          <p className="message error" role="alert"><CircleAlert size={18} />{viewedEntry.error}</p>
                          <button type="button" className="button secondary compact retry-answer"
                            disabled={actionsLocked || session.autoPaused} onClick={() => scan.retry(viewedEntry.id)}>{readingCode ? "重新解析" : "重新解题"}</button>
                        </>
                      ) : viewedEntry.phase === "solving" && <p className="message notice" role="status"><LoaderCircle className="spinner" size={18} />{readingCode ? "正在解析代码…" : "正在解题…"}</p>}
                    </>
                  )}
                </article>
              )}
              {notice && <p className="message notice" role="status">{notice}</p>}
            </aside>
          )}
        </main>
      ) : (
        <>
          <header className="topbar">
            <div className="topbar-inner">
              <button type="button" className="brand" onClick={goHome} disabled={workflowBusy} aria-label="算法题助手首页">
                <span className="brand-icon"><ScanLine size={21} /></span><span>算法题助手</span>
              </button>
              <div className="home-toolbar-actions">
                <HistoryButton onClick={showArchive} />
                {view === "answer" ? (
                  <button type="button" className="button primary" onClick={() => openScanner(mode)} disabled={workflowBusy}><Camera size={17} />返回相机扫描</button>
                ) : (
                  <button type="button" className="button quiet key-button" onClick={() => showKeyDialog()} disabled={busy}>
                    {keySet ? <Check size={17} /> : <KeyRound size={17} />}<span>{!keySet ? "OpenAI 密钥" : temporaryKey ? "临时密钥" : "密钥已保存"}</span>
                  </button>
                )}
              </div>
            </div>
          </header>

          <main className={`workspace${view === "answer" ? " answer-workspace" : ""}`}>
            {view === "home" && (
              <>
                <BackToHome className="solver-back" />
                <div className="intro"><h1>选择模式</h1><p>用横屏相机扫描，或从图片收录。</p></div>
                <div className="solver-modes">
                  <section className="panel solver-option">
                    <button type="button" className="mode-enter" aria-label="解题" disabled={imageBusy}
                      onClick={() => openScanner("solve")}>
                      <span className="mode-icon"><ScanLine size={27} /></span>
                      <span className="mode-title">解题 <ArrowRight size={22} /></span>
                      <span className="mode-description">扫描算法题或选择题，生成答案。代码写好后可打开分析。</span>
                    </button>
                    <button type="button" className="button secondary" onClick={() => imageInput.current?.click()} disabled={imageBusy}>
                      <ImagePlus size={18} />选择题目照片
                    </button>
                  </section>
                  <section className="panel solver-option mode-read">
                    <button type="button" className="mode-enter" aria-label="看题" disabled={imageBusy}
                      onClick={() => openScanner("read")}>
                      <span className="mode-icon"><CodeXml size={27} /></span>
                      <span className="mode-title">看题 <ArrowRight size={22} /></span>
                      <span className="mode-description">无需行号。逐屏收录代码和说明，由 AI 拼接、解析并标出推测内容。</span>
                    </button>
                    <button type="button" className="button secondary" onClick={() => codeInput.current?.click()} disabled={imageBusy}>
                      <ImagePlus size={18} />选择代码图片
                    </button>
                  </section>
                </div>
                {imageBusy && <p className="message notice" role="status">正在读取图片…</p>}
                {photoError && <p className="message error" role="alert"><CircleAlert size={17} />{photoError}</p>}
                <section className="panel display-links" aria-label="双设备展示">
                  <h2>双设备展示</h2>
                  <div className="display-link-actions">
                    <button type="button" className="button secondary" onClick={() => displayDialog.current?.showModal()}>
                      <Monitor size={18} />{sharing.paired ? "展示屏已连接" : "连接展示屏"}
                    </button>
                    <a className="button secondary" href="/display">接收答案</a>
                  </div>
                </section>
              </>
            )}

            {view === "images" && (
              <section className="panel photo-panel read-images" aria-labelledby="images-heading">
                <div className="panel-head">
                  <h1 id="images-heading"><CodeXml size={20} />看题 · 代码图片</h1>
                  <button type="button" className="button secondary compact" onClick={goHome} disabled={workflowBusy || imageBusy}>返回模式选择</button>
                </div>
                {/* eslint-disable-next-line @next/next/no-img-element -- Object URLs are local to the current browser. */}
                {photoUrl && !session.hold && <img className="photo-preview" src={photoUrl} alt="待收录的代码图片" />}
                {photo && !session.hold && <p className="privacy-note">可加入代码和相关说明。点击收录和解析会将画面发送给 OpenAI。</p>}
                <div className="photo-actions">
                  {!session.hold && <>
                    {photo && <button type="button" className="button primary compact" onClick={() => void addPhoto(photo)}
                      disabled={actionsLocked || imageBusy || readFull}>收录图片</button>}
                    <button type="button" className="button secondary compact" onClick={() => codeInput.current?.click()}
                      disabled={actionsLocked || imageBusy || readFull}><ImagePlus size={17} />{readFull ? `已满 ${maxReadFrames} 屏` : photo ? "换一张图片" : "加录图片"}</button>
                    {photo && currentEntry && <button type="button" className="button secondary compact"
                      onClick={() => setSelection(null)} disabled={actionsLocked || imageBusy}>取消本张</button>}
                    {session.captureControl && <CaptureControls control={session.captureControl} choice={false}
                      editorHasRows={!!currentEntry} failed={currentEntry?.phase === "failed"}
                      disabled={actionsLocked || imageBusy || !!photo} onClick={scan.click} />}
                  </>}
                  {appendCode && <button type="button" className="button primary compact" onClick={appendCode}>继续加录</button>}
                  {currentEntry && <button type="button" className="button secondary compact" disabled={imageBusy}
                    onClick={() => { switchQuestion(); setSelection(null); }}>下一题</button>}
                  <button type="button" className="button secondary compact" onClick={() => displayDialog.current?.showModal()}>
                    <Monitor size={17} />{sharing.paired ? "展示屏已连接" : "连接展示屏"}
                  </button>
                </div>
                {photoError && <p className="message error" role="alert">{photoError}</p>}
                {session.startedAt && <p className="message notice" role="status">{session.message}</p>}
                {currentEntry?.error && <p className="message error" role="alert">{currentEntry.error}</p>}
                {currentEntry && <CapturePanes readingCode key={currentEntry.id} firstLine={currentEntry.firstLine}
                  readFrames={currentEntry.readFrames} frameCount={currentEntry.frameCount} unnumbered={currentEntry.unnumbered} separatePages={currentEntry.separatePages}
                  rows={currentEntry.editorCollection?.rows} editorPhoto={currentEntry.editorPhoto} stage={currentEntry.phase === "collecting" ? "editor" : currentEntry.phase}
                  answer={currentEntry.answer?.code} analysis={currentEntry.answer} />}
              </section>
            )}

            {view === "photo" && (
              <section className="panel photo-panel" aria-labelledby="photo-heading">
                <div className="panel-head"><h1 id="photo-heading"><ImagePlus size={20} />题目照片</h1></div>
                {/* eslint-disable-next-line @next/next/no-img-element -- Preview the local object URL without an image server. */}
                {photoUrl && <img className="photo-preview" src={photoUrl} alt="待分析的题目照片" />}
                {busy ? <p className="message notice" role="status"><LoaderCircle className="spinner" size={19} />正在读取题面并解题</p> :
                  failure ? <p className="message error" role="alert"><CircleAlert size={19} />{failure}</p> :
                  solved ? <p className="message notice" role="status"><Check size={19} />{solved.title} · 已解答</p> : null}
                {photoError && <p className="message error" role="alert"><CircleAlert size={19} />{photoError}</p>}
                <div className="photo-actions">
                  {busy ? <button type="button" className="button secondary" onClick={() => responseRequest.current?.abort()}>取消分析</button> :
                    solved ? <button type="button" className="button primary" onClick={() => openAnswer(solved)}><Terminal size={18} />进入解题界面</button> :
                    <button type="button" className="button primary" onClick={() => { if (photo) void analyze(photo); }} disabled={imageBusy}><ScanLine size={19} />扫描并解题</button>}
                  <button type="button" className="button secondary" onClick={() => imageInput.current?.click()} disabled={busy || imageBusy}><ImagePlus size={18} />换一张照片</button>
                </div>
                <p className="privacy-note">点击扫描后，照片会发送给 OpenAI。</p>
                {notice && <p className="message notice" role="status">{notice}</p>}
              </section>
            )}

            {view === "answer" && solved && (
              <section className="panel answer" aria-labelledby="answer-title">
                <h1 id="answer-title" ref={answerHeading} tabIndex={-1}>{solved.title}</h1>
                {(voiceBusy || voiceMessage) && <div className="message notice" role="status">
                  {voiceMessage || "正在播放 AI 语音。"}
                  {voiceBusy && voiceMessage && <button type="button" className="button secondary compact" onClick={testVoice}>继续播报</button>}
                </div>}
                <AnswerContent key={openedAnswerId} answer={solved} onCopy={copyCode}
                  activeLine={activeCodeLine?.entryId === openedAnswerId ? activeCodeLine.number : null}
                  onReadLine={voiceAvailable ? line => readAnswerLine(openedAnswerId, solved, line) : undefined} />
                <div className="answer-actions">
                  <button type="button" className="button primary" onClick={() => openScanner(mode)} disabled={workflowBusy}><Camera size={18} />返回相机扫描</button>
                  <button type="button" className="button secondary" onClick={downloadAnswer}><Download size={17} />{solved.readingCode ? "下载解析" : "下载解答"}</button>
                </div>
                {notice && <p className="message notice" role="status">{notice}</p>}
              </section>
            )}
          </main>
        </>
      )}

      <input ref={codeInput} type="file" accept="image/*" aria-label="选择代码图片" onChange={event => void selectPhoto(event, true)} hidden />
      <input ref={imageInput} type="file" accept="image/*" aria-label="选择题目照片" onChange={selectPhoto} hidden />
      <ShareDisplayDialog dialogRef={displayDialog} share={sharing} />
      <HistoryDialog dialogRef={archiveDialog} onReviewAnswer={view === "home" && !actionsLocked ? openSavedAnswer : undefined} />
      {voiceAvailable && (
        <dialog ref={voiceDialog} className="key-dialog voice-dialog" aria-labelledby="voice-title">
          <div className="dialog-head">
            <h2 id="voice-title"><Volume2 size={21} />语音播报</h2>
            <button type="button" className="icon-button" aria-label="关闭语音设置" onClick={() => voiceDialog.current?.close()}><X size={21} /></button>
          </div>
          <p role="status">{voiceMessage || (workflowBusy ? workflowMessage
            : voiceEnabled ? "中文播报已开启。可试播听中英混读效果。" : "中文播报已关闭。")}</p>
          <p>语音由 AI 生成，使用当前 OpenAI API 密钥。</p>
          <div className="dialog-actions">
            <button type="button" className="button secondary" disabled={actionsLocked} onClick={toggleVoice}>{voiceEnabled ? "关闭语音" : "开启语音"}</button>
            <button type="button" className="button primary" disabled={actionsLocked && !(voiceBusy && voiceMessage)}
              onClick={testVoice}>{voiceBusy && voiceMessage ? "继续播报" : "试播语音"}</button>
          </div>
        </dialog>
      )}
      <dialog ref={keyDialog} className="key-dialog" aria-labelledby="key-title" onClose={() => {
        afterKey.current = null;
        if (keyInput.current) keyInput.current.value = "";
        setKeyError("");
      }}>
        <form onSubmit={applyKey}>
          <div className="dialog-head"><h2 id="key-title"><KeyRound size={21} />OpenAI API 密钥</h2><button type="button" className="icon-button" aria-label="关闭" onClick={() => keyDialog.current?.close()}><X size={21} /></button></div>
          <p>密钥保存在此浏览器中，刷新后会自动恢复。更换设备或浏览器时需重新输入。</p>
          {temporaryKey && <p className="message notice" role="status">此浏览器未允许保存，当前密钥只能使用到关闭或刷新页面。</p>}
          <label htmlFor="api-key">API 密钥</label>
          <input id="api-key" ref={keyInput} type="password" placeholder="sk-…" maxLength={515} autoComplete="off" autoCorrect="off" autoCapitalize="none" spellCheck={false} />
          {keyError && <p className="message error" role="alert">{keyError}</p>}
          <div className="dialog-actions">
            {keySet && <button type="button" className="button quiet" onClick={clearKey}>清除密钥</button>}
            <button type="submit" className="button primary">应用密钥</button>
          </div>
        </form>
      </dialog>
    </>
  );
}

function CollectionProgress({ collection, running }: { collection: ScanEntry["collection"]; running: boolean }) {
  const observed = Object.entries(collection?.sections ?? {}).filter(([, text]) => !!text)
    .map(([section]) => collectionSectionLabels.get(section));
  const missing = collection?.missing.map(section => collectionSectionLabels.get(section) ?? section) ?? [];
  return (
    <div className="scan-collection" role="status">
      <div className="scan-collection-progress">
        <strong>{running ? "正在收集题面" : "题面未收集完整"}</strong>
        {collection && <span>已收集 {collection.frames} 个画面</span>}
      </div>
      {observed.length > 0 && <p><strong>已识别</strong> {observed.join("、")}</p>}
      {missing.length > 0 && <p><strong>待补充</strong> {missing.join("、")}</p>}
      {running && <p>继续滚动即可收录本题。换题时点「下一题」。</p>}
    </div>
  );
}

function AnswerContent({ answer, onCopy, activeLine, onReadLine }: {
  answer: Answer;
  onCopy: (code: string) => void;
  activeLine: number | null;
  onReadLine?: (line: number) => void;
}) {
  if (answer.readingCode) return <ReadCodeResult code={answer.code} firstLine={answer.firstLine} analysis={answer} />;
  const choice = isChoiceKind(answer.kind) ? answer.kind : null;
  return (
    <>
      {answer.message && <p className="message notice" role="status">{answer.message}</p>}
      {choice ? <p>答案 {(answer.selectedOptions ?? []).join("、")}</p> : <>
        <div className="code-block">
          <div className="code-head">
            <span>完整 Python 3 代码</span>
            <div className="answer-actions-inline">
              <AnalysisButton analysis={answer} inline />
              <button type="button" onClick={() => onCopy(answer.code)}><Clipboard size={16} />复制代码</button>
            </div>
          </div>
          <CodeLineReader code={answer.code} activeLine={activeLine} onReadLine={onReadLine} />
        </div>
      </>}
      {answer.statement && <p className="preserve-lines">{answer.statement}</p>}
    </>
  );
}
