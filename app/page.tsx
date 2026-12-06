"use client";

import { useEffect, useEffectEvent, useRef, useState } from "react";
import type { ChangeEvent, FormEvent } from "react";
import {
  Camera, Check, CircleAlert, Clipboard, Download, History, ImagePlus,
  KeyRound, LoaderCircle, Monitor, ScanLine, Terminal, Volume2, X,
} from "lucide-react";
import { normalizePhoto } from "./camera";
import { sourcePhotoPreview } from "./source-photo";
import Scanner, { enterScannerFullscreen, leaveScannerFullscreen } from "./scanner";
import CodeLineReader from "./code-line-reader";
import CapturePanes from "./capture-panes";
import AnswerPanel from "./display/answer-panel";
import HistoryDialog, { HistoryButton } from "./history-dialog";
import { historyFromEntry, savePhotoHistory, saveScanHistory, type HistoryRecord } from "./scan-history";
import { downloadBlob } from "./download-blob";
import { editorLabels } from "./editor-template";
import { ShareDisplayDialog, useDisplayShare } from "./display-share";
import { isChoiceKind, solvePhoto, useScanSession } from "./scan-session";
import type { Answer, ScanEntry, ScanVoiceEvent } from "./scan-session";
import { ScanVoice, supportsScanVoice, synthesizeMandarin } from "./scan-voice";
import type { SpokenCodeLine } from "./scan-voice";

type View = "home" | "scanner" | "photo" | "answer";

const apiKeyStorage = "algorithm-camera-openai-key";
const apiKeyPattern = /^sk-[\w-]{8,512}$/;
const questionTypeLabels = { algorithm: "算法题", single_choice: "单选题", multiple_choice: "多选题" };
const collectionSectionLabels = new Map([
  ["description", "题干"], ["input", "输入说明"], ["output", "输出说明"],
  ["examples", "样例"], ["constraints", "约束"], ["template", "代码模板"],
]);

export default function Home() {
  const imageInput = useRef<HTMLInputElement>(null);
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
  const [photo, setPhoto] = useState<Blob | null>(null);
  const [photoUrl, setPhotoUrl] = useState("");
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [openedAnswerId, setOpenedAnswerId] = useState("photo-answer");
  const [busy, setBusy] = useState(false);
  const [photoError, setPhotoError] = useState("");
  const [solveError, setSolveError] = useState("");
  const [notice, setNotice] = useState("");
  const [historySelection, setHistorySelection] = useState<string | null>(null);
  const [exporting, setExporting] = useState(false);
  const [pdfError, setPdfError] = useState("");
  const [voiceAvailable, setVoiceAvailable] = useState(false);
  const [voiceEnabled, setVoiceEnabled] = useState(true);
  const [voiceMessage, setVoiceMessage] = useState("");
  const [voiceBusy, setVoiceBusy] = useState(false);
  const [activeCodeLine, setActiveCodeLine] = useState<SpokenCodeLine | null>(null);
  const scan = useScanSession(narrateScan, () => voice.current?.isBusy() ?? false);
  const session = scan.snapshot;
  const currentEntry = session.entries.find(entry => entry.id === session.currentId);
  const liveScanMessage = session.startedAt ? session.message : "等待开始扫描。";
  const sharing = useDisplayShare(currentEntry ? {
    historyId: currentEntry.historyId,
    savedAt: currentEntry.savedAt,
    historyVersion: currentEntry.historyVersion,
    number: currentEntry.problem.number,
    title: currentEntry.problem.title,
    kind: currentEntry.problem.kind,
    phase: currentEntry.phase,
    summary: (currentEntry.answer?.summary ?? currentEntry.problem.summary).slice(0, 8000),
    statement: currentEntry.statementTranscript.slice(0, 24_000),
    statementPhoto: currentEntry.statementPhoto,
    editorPhoto: currentEntry.phase === "solved" ? undefined : currentEntry.editorPhoto,
    code: currentEntry.answer?.code ?? "",
    approach: currentEntry.answer?.approach.slice(0, 24_000) ?? "",
    complexity: currentEntry.answer?.complexity.slice(0, 4000) ?? "",
    options: currentEntry.answer?.options ?? currentEntry.problem.options,
    selectedOptions: currentEntry.answer?.selectedOptions ?? [],
    error: currentEntry.error?.slice(0, 1200),
    editorRows: currentEntry.phase === "solved" ? undefined : currentEntry.editorCollection?.rows,
  } : null, {
    message: liveScanMessage,
    collection: session.long,
    missing: currentEntry?.phase === "collecting" && !currentEntry.editorCollection ? currentEntry.collection?.missing ?? [] : [],
    collectionTarget: session.running && currentEntry?.phase === "collecting" ? currentEntry.editorCollection ? "editor" : "statement" : undefined,
    partialAnswer: !!currentEntry?.partialAnswer,
    hold: session.hold,
    captureControl: session.autoPaused ? undefined : session.captureControl,
    captureBlocked: session.autoPaused || undefined,
  }, scan.resume, scan.handleCaptureRequest);
  const viewedEntry = historySelection ? session.entries.find(entry => entry.id === historySelection) : currentEntry;
  const ended = !!session.startedAt && !session.running;
  const workflowBusy = !!session.pending || voiceBusy;
  const actionsLocked = workflowBusy || session.detectBusy;
  const workflowMessage = voiceBusy
    ? session.running ? "正在播放 AI 语音，扫描已暂停。" : "正在播放 AI 语音。"
    : session.running ? "正在解题，扫描已暂停。" : "正在完成已识别的题目。";
  const resumingScan = session.running && !historySelection && !session.hold && currentEntry?.phase === "solved";
  const split = !sharing.paired && !resumingScan && (!!session.entries.length || ended);
  const focusedEntry = split && viewedEntry && !isChoiceKind(viewedEntry.problem.kind) &&
    (viewedEntry.phase === "solving" || viewedEntry.phase === "solved") ? viewedEntry : undefined;
  const focusedAnswer = focusedEntry?.answer;
  const solvedEntries = session.entries.filter(entry => entry.phase === "solved" && entry.answer);
  const sessionHistory = ended ? solvedEntries : solvedEntries.filter(entry => entry.id !== session.currentId);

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

  useEffect(() => {
    setVoiceAvailable(supportsScanVoice());

    return () => {
      responseRequest.current?.abort();
      voice.current?.stop();
      leaveScannerFullscreen();
    };
  }, []);

  useEffect(() => {
    if (!photo) { setPhotoUrl(""); return; }
    const url = URL.createObjectURL(photo);
    setPhotoUrl(url);
    return () => URL.revokeObjectURL(url);
  }, [photo]);

  useEffect(() => {
    window.scrollTo(0, 0);
    if (view === "answer") answerHeading.current?.focus({ preventScroll: true });
  }, [view]);

  useEffect(() => {
    rightPane.current?.scrollTo(0, 0);
    setNotice("");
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

  function openScanner() {
    if (scan.isBusy()) return;
    enterScannerFullscreen();
    clearAnalysis();
    setPhoto(null);
    setPhotoError("");
    setView("scanner");
  }

  function goHome() {
    if (scan.isWorkflowBusy()) return;
    scan.stop();
    const ongoing = responseRequest.current;
    responseRequest.current = null;
    ongoing?.abort();
    setBusy(false);
    clearAnalysis();
    setPhoto(null);
    setPhotoError("");
    leaveScannerFullscreen();
    setView("home");
  }

  function startScannerSession() {
    if (scan.isBusy()) return;
    if (!sessionKey.current) { showKeyDialog(startScannerSession); return; }
    if (voiceAvailable) scanVoice().prime();
    setVoiceMessage("");
    setHistorySelection(null);
    setPdfError("");
    setNotice("");
    scan.start(sessionKey.current);
  }

  function openScanHistory(entry: ScanEntry) {
    if (!entry.answer || scan.isBusy()) return;
    setHistorySelection(entry.id);
    if (voiceAvailable && voiceEnabled) scanVoice().replay(entry.problem, entry.answer, entry.id);
  }

  function openSavedAnswer(record: HistoryRecord) {
    if (scan.isBusy()) return;
    const result: Answer = { ...record, status: "solved", message: "", options: record.options?.slice(), selectedOptions: record.selectedOptions?.slice() };
    const entryId = `saved:${record.id}`;
    openAnswer(result, entryId);
    if (voiceEnabled && voiceAvailable) {
      const number = result.title.match(/^\s*#?(\d+)\s*(?:[.、:：-]|$)/u)?.[1] ?? "";
      const replay = () => scanVoice().replay({ number, title: result.title }, result, entryId);
      if (sessionKey.current) replay();
      else showKeyDialog(replay);
    }
  }

  function openAnswer(result: Answer, entryId = "photo-answer") {
    leaveScannerFullscreen();
    setAnswer(result);
    setOpenedAnswerId(entryId);
    setVoiceMessage("");
    setNotice("");
    setView("answer");
  }

  async function selectPhoto(event: ChangeEvent<HTMLInputElement>) {
    const file = event.currentTarget.files?.[0];
    event.currentTarget.value = "";
    if (!file) return;
    setPhotoError("");
    setImageBusy(true);
    try {
      setPhoto(await normalizePhoto(file));
      photoId.current = crypto.randomUUID();
      clearAnalysis();
      setView("photo");
    } catch (error) {
      setPhotoError(error instanceof Error ? error.message : "无法读取这张照片。");
    } finally {
      setImageBusy(false);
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

  function downloadAnswer() {
    if (answer?.status !== "solved") return;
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
      const { downloadHistoryPdf } = await import("./session-pdf");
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
            <Scanner enabled={!ended} running={session.running} split={split} detectBusy={session.detectBusy}
              autoPaused={session.autoPaused} keyRevision={session.keyRevision} holding={!!session.hold}
              onResume={() => { if (session.hold) scan.resume(session.hold.id); }}
              collecting={currentEntry?.phase === "collecting"} canSupplement={currentEntry?.needsMore === true}
              editorCapture={currentEntry?.phase === "collecting" && !!currentEntry.editorCollection}
              editorHasFrames={!!currentEntry?.editorCollection?.frames} onSkipEditor={scan.skipEditor}
              onRetryAnswer={sharing.paired && currentEntry?.phase === "failed" ? () => scan.retry(currentEntry.id) : undefined}
              workflowBusy={workflowBusy} workflowMessage={workflowMessage}
              voiceAvailable={voiceAvailable} voiceEnabled={voiceEnabled} voiceMessage={voiceMessage}
              onConfigureVoice={() => voiceDialog.current?.showModal()} onTestVoice={testVoice}
              onConnectDisplay={() => displayDialog.current?.showModal()} displayConnected={sharing.paired}
              onOpenHistory={showArchive}
              message={sharing.paired ? liveScanMessage : session.message}
              onCollectionTick={scan.tickCollection} onTimedScanFinished={scan.finishTimedScan}
              manualCapture={session.manualCapture} onManualScanFinished={scan.finishManualScan}
              onFinishCollection={() => scan.finishCurrentCollection()}
              onFrame={scan.scanFrame} onStart={startScannerSession} onStop={scan.stop}
              onExit={goHome} onConfigureKey={() => showKeyDialog()} />
          </div>
          {focusedEntry && (
            <section className="scan-full-answer" aria-label="本场算法题解答">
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
                {session.hold && <button type="button" className="button primary compact" onClick={() => {
                  setHistorySelection(null);
                  if (session.hold) scan.resume(session.hold.id);
                }}>继续检测</button>}
                {session.running && historySelection && !session.hold && <button type="button" className="button primary compact"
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
                {voiceAvailable && <button type="button" className="icon-button" aria-label="语音设置" title="语音设置"
                  onClick={() => voiceDialog.current?.showModal()}><Volume2 size={18} /></button>}
                <button type="button" className="icon-button" aria-label="设置 API 密钥" title="设置 API 密钥" disabled={actionsLocked}
                  onClick={() => showKeyDialog()}><KeyRound size={18} /></button>
                <button type="button" className="icon-button" aria-label="退出扫描" title="退出扫描" disabled={workflowBusy}
                  onClick={goHome}><X size={18} /></button>
                {pdfError && <span role="alert">{pdfError}</span>}
                {notice && <span role="status">{notice}</span>}
              </header>
              {focusedAnswer ? (
                <AnswerPanel code={focusedAnswer.code} notice={focusedAnswer.message || undefined}
                  onCopy={() => copyCode(focusedAnswer.code)}
                  activeLine={activeCodeLine?.entryId === focusedEntry.id ? activeCodeLine.number : null}
                  onReadLine={voiceAvailable ? line => readAnswerLine(focusedEntry.id, focusedAnswer, line) : undefined} />
              ) : <p className="scan-answer-wait" role="status"><LoaderCircle className="spinner" size={20} />正在解题…</p>}
            </section>
          )}
          {split && !focusedEntry && (
            <aside className="scan-answer-pane" ref={rightPane} aria-label="解题与历史记录">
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
                        <span className="history-kind">{questionTypeLabels[entry.problem.kind ?? "algorithm"]}</span>
                      </button>
                    </li>
                  ))}</ul>
                ) : <p>切换题目后，已完成的解答会出现在这里。</p>}
              </details>
              {ended && (
                <div className="scan-export">
                  <div><strong>扫描已结束</strong><p>{session.pending ? `还有 ${session.pending} 道已识别题目正在解答。` : `本场已解答 ${solvedEntries.length} 道题。`}</p></div>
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
                  {viewedEntry.answer ? (
                    <AnswerContent answer={viewedEntry.answer} onCopy={copyCode}
                      activeLine={activeCodeLine?.entryId === viewedEntry.id ? activeCodeLine.number : null}
                      onReadLine={voiceAvailable ? line => readAnswerLine(viewedEntry.id, viewedEntry.answer, line) : undefined} />
                  ) : (
                    <>
                      {viewedEntry.phase === "collecting" && !viewedEntry.editorCollection && (
                        <CollectionProgress collection={viewedEntry.collection} running={session.running} />
                      )}
                      {viewedEntry.problem.kind === "algorithm" ? (
                        <div className="local-capture-panes">
                          <CapturePanes key={viewedEntry.id} statement={viewedEntry.statementTranscript}
                            statementPhoto={viewedEntry.statementPhoto} editorPhoto={viewedEntry.editorPhoto}
                            rows={viewedEntry.editorCollection?.rows}
                            collectingEditor={viewedEntry.phase === "collecting" && !!viewedEntry.editorCollection} />
                        </div>
                      )
                        : viewedEntry.statementTranscript && <p className="preserve-lines">{viewedEntry.statementTranscript}</p>}
                      {viewedEntry.phase === "failed" ? (
                        <>
                          <p className="message error" role="alert"><CircleAlert size={18} />{viewedEntry.error}</p>
                          <button type="button" className="button secondary compact retry-answer"
                            disabled={actionsLocked || session.autoPaused} onClick={() => scan.retry(viewedEntry.id)}>重新解题</button>
                        </>
                      ) : viewedEntry.phase === "solving" && <p className="message notice" role="status"><LoaderCircle className="spinner" size={18} />正在解题…</p>}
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
                  <button type="button" className="button primary" onClick={openScanner} disabled={workflowBusy}><Camera size={17} />返回相机扫描</button>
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
                <div className="intro"><h1>相机解题</h1><p>开始扫描后，自动识别算法题、单选题和多选题，并在相机旁显示解答。</p></div>
                <section className="panel start-panel" aria-labelledby="start-heading">
                  <div className="start-icon" aria-hidden="true"><Camera size={35} strokeWidth={1.5} /></div>
                  <div className="start-copy"><h2 id="start-heading">横屏相机扫描</h2><p>拍清题干和全部选项，或算法题的样例与约束。</p></div>
                  <div className="start-actions">
                    <button type="button" className="button primary" onClick={openScanner} disabled={imageBusy}><Camera size={19} />拍摄</button>
                    <button type="button" className="button secondary" onClick={() => imageInput.current?.click()} disabled={imageBusy}>
                      {imageBusy ? <LoaderCircle className="spinner" size={18} /> : <ImagePlus size={18} />}选择照片
                    </button>
                  </div>
                  {photoError && <p className="message error" role="alert"><CircleAlert size={17} />{photoError}</p>}
                </section>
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

            {view === "photo" && (
              <section className="panel photo-panel" aria-labelledby="photo-heading">
                <div className="panel-head"><h1 id="photo-heading"><ImagePlus size={20} />题目照片</h1></div>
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
                <AnswerContent answer={solved} onCopy={copyCode}
                  activeLine={activeCodeLine?.entryId === openedAnswerId ? activeCodeLine.number : null}
                  onReadLine={voiceAvailable ? line => readAnswerLine(openedAnswerId, solved, line) : undefined} />
                <div className="answer-actions">
                  <button type="button" className="button primary" onClick={openScanner} disabled={workflowBusy}><Camera size={18} />返回相机扫描</button>
                  <button type="button" className="button secondary" onClick={downloadAnswer}><Download size={17} />下载解答</button>
                </div>
                {notice && <p className="message notice" role="status">{notice}</p>}
              </section>
            )}
          </main>
        </>
      )}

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
      {running && <p>滚动同一道题，或点「补拍到本题」。</p>}
    </div>
  );
}

function AnswerContent({ answer, onCopy, activeLine, onReadLine }: {
  answer: Answer;
  onCopy: (code: string) => void;
  activeLine: number | null;
  onReadLine?: (line: number) => void;
}) {
  const choice = isChoiceKind(answer.kind) ? answer.kind : null;
  return (
    <>
      {answer.message && <p className="message notice" role="status">{answer.message}</p>}
      {choice ? <p>答案 {(answer.selectedOptions ?? []).join("、")}</p> : <>
        <div className="code-block">
          <div className="code-head"><span>完整 Python 3 代码</span><button type="button" onClick={() => onCopy(answer.code)}><Clipboard size={16} />复制代码</button></div>
          <CodeLineReader code={answer.code} activeLine={activeLine} onReadLine={onReadLine} />
        </div>
      </>}
      {answer.statement && <p className="preserve-lines">{answer.statement}</p>}
    </>
  );
}
