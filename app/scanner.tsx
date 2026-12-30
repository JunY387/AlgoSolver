"use client";

import { useEffect, useEffectEvent, useLayoutEffect, useRef, useState } from "react";
import { Camera, CircleAlert, History, KeyRound, LoaderCircle, Monitor, RotateCw, ScanLine, Smartphone, Square, Volume2, VolumeX, X } from "lucide-react";
import { applyNativeZoom, AutoScanGate, canReadFrame, capturePhoto, getNativeZoom, makeFrameReader, startRearCamera, stopCamera } from "./camera";
import type { FrameFingerprint, FrameOutcome } from "./camera";
import CaptureControls from "./capture-controls";
import type { CaptureClick, CaptureControl, ManualCaptureRequest } from "./display-snapshot";
import CameraZoom from "./camera-zoom";
import "./scanner.css";

type ScannerProps = {
  readingCode?: boolean;
  onAppendCode?: () => void;
  enabled: boolean;
  running: boolean;
  split: boolean;
  detectBusy: boolean;
  autoPaused: boolean;
  holding: boolean;
  questionId: string | null;
  onNextQuestion: () => void;
  collecting: boolean;
  choiceCapture: boolean;
  editorCapture: boolean;
  editorHasFrames: boolean;
  failed: boolean;
  control?: CaptureControl;
  onClick: (action: CaptureClick) => void;
  workflowBusy: boolean;
  workflowMessage: string;
  keyRevision: number;
  voiceAvailable: boolean;
  voiceEnabled: boolean;
  voiceMessage: string;
  onConfigureVoice: () => void;
  onConnectDisplay: () => void;
  onOpenHistory: () => void;
  displayConnected: boolean;
  manualCapture?: ManualCaptureRequest;
  onManualScanFinished: (scanId: string, error?: string) => void;
  onTestVoice: () => void;
  message: string;
  onFrame: (photo: Blob, manual: ManualCaptureRequest | undefined, expectedEntryId?: string | null) => Promise<FrameOutcome | null>;
  onStart: () => void;
  onStop: () => void;
  onExit: () => void;
  onConfigureKey: () => void;
};

type CameraState =
  | { status: "starting" | "ready" | "paused" }
  | { status: "error"; message: string };

const FRAME_SAMPLE_MS = 450;
const MAX_DIGITAL_ZOOM = 3;
const ZOOM_INCREMENT = 0.5;

type CameraZoomState =
  | ({ mode: "native" } & NonNullable<ReturnType<typeof getNativeZoom>>)
  | { mode: "digital"; base: number; value: number };

const defaultZoom: CameraZoomState = { mode: "digital", base: 1, value: 1 };

type LockableOrientation = ScreenOrientation & {
  lock?: (orientation: "landscape") => Promise<void>;
};

let scannerActive = false;
let ownsFullscreen = false;
let lockedOrientation: ScreenOrientation | null = null;

function exitRootFullscreen() {
  if (document.fullscreenElement === document.documentElement && document.exitFullscreen) {
    void document.exitFullscreen().catch(() => {});
  }
}

async function lockLandscape() {
  const orientation: LockableOrientation | undefined = window.screen.orientation;
  if (!orientation?.lock) return;

  try {
    await orientation.lock("landscape");
    if (scannerActive) lockedOrientation = orientation;
    else orientation.unlock();
  } catch { /* A viewport orientation check also works without an orientation lock. */ }
}

export function enterScannerFullscreen() {
  if (scannerActive) return;
  scannerActive = true;

  const root = document.documentElement;
  if (document.fullscreenElement || !root.requestFullscreen) {
    void lockLandscape();
    return;
  }

  try {
    void root.requestFullscreen().then(() => {
      if (document.fullscreenElement !== root) return;
      if (!scannerActive) {
        exitRootFullscreen();
        return;
      }

      ownsFullscreen = true;
      return lockLandscape();
    }).catch(() => {});
  } catch { /* The scanner remains viewport-filling without native fullscreen. */ }
}

export function leaveScannerFullscreen() {
  scannerActive = false;
  if (lockedOrientation) {
    try { lockedOrientation.unlock(); }
    catch { /* The browser may already have released the lock. */ }
    lockedOrientation = null;
  }
  if (ownsFullscreen) {
    ownsFullscreen = false;
    exitRootFullscreen();
  }
}

export default function Scanner({ readingCode, onAppendCode, enabled, running, split, detectBusy, autoPaused, holding, questionId, onNextQuestion, collecting, choiceCapture, editorCapture, editorHasFrames, failed, control, onClick, keyRevision,
  workflowBusy, workflowMessage,
  voiceAvailable, voiceEnabled, voiceMessage, onConfigureVoice, onTestVoice, onConnectDisplay, onOpenHistory, displayConnected,
  manualCapture, onManualScanFinished,
  message, onFrame, onStart, onStop, onExit, onConfigureKey }: ScannerProps) {
  const video = useRef<HTMLVideoElement>(null);
  const sessionGate = useRef<AutoScanGate | null>(null);
  const lastSubmittedFrame = useRef<FrameFingerprint | null>(null);
  const frameReader = useRef<ReturnType<typeof makeFrameReader> | undefined>(undefined);
  const captureLock = useRef(false);
  const captureRevision = useRef(0);
  const zoomRequest = useRef<MediaStreamTrack | null>(null);
  const zoomRevision = useRef(0);
  const [cameraAttempt, setCameraAttempt] = useState(0);
  const [camera, setCamera] = useState<CameraState>({ status: "starting" });
  const [zoom, setZoom] = useState<CameraZoomState>(defaultZoom);
  const [zoomChanging, setZoomChanging] = useState(false);
  const [capturing, setCapturing] = useState(false);
  const [failure, setFailure] = useState<{ questionId: string | null; message: string }>();
  const captureError = failure?.questionId === questionId ? failure.message : "";
  function setCaptureError(message: string) {
    setFailure(message ? { questionId, message } : undefined);
  }
  const lastManualScan = useRef<string | undefined>(undefined);
  const digitalZoom = zoom.mode === "digital" ? zoom.value / zoom.base : 1;

  useLayoutEffect(() => {
    if (!enabled || !running) {
      lastSubmittedFrame.current = null;
      return;
    }
    const gate = new AutoScanGate();
    // Reopening an explanation to add pages should wait for a new scene.
    if (readingCode) gate.resetScene(lastSubmittedFrame.current);
    sessionGate.current = gate;
    return () => {
      if (sessionGate.current === gate) sessionGate.current = null;
    };
  }, [enabled, running, keyRevision, holding, readingCode]);

  useLayoutEffect(() => {
    // Switching capture targets does not mean the physical scene has changed.
    sessionGate.current?.resetScene(lastSubmittedFrame.current);
  }, [editorCapture]);

  useLayoutEffect(() => {
    captureRevision.current++;
    sessionGate.current?.resetObservation();
  }, [workflowBusy]);

  useLayoutEffect(() => {
    if (questionId !== null) return;
    captureRevision.current++;
    // Give the user time to move the camera off the previous question.
    // A manual capture can still start a new entry from the same view.
    sessionGate.current?.resetScene(lastSubmittedFrame.current);
  }, [questionId]);

  useEffect(() => {
    const preview = video.current;
    if (!enabled || !preview) return;

    let disposed = false;
    let opened: MediaStream | null = null;
    let opening = false;
    let resumeRequested = false;
    let generation = 0;

    function releaseCamera() {
      generation++;
      zoomRequest.current = null;
      if (!opened) return;
      for (const track of opened.getVideoTracks()) track.removeEventListener("ended", handleEnded);
      stopCamera(opened);
      if (preview && preview.srcObject === opened) preview.srcObject = null;
      opened = null;
    }

    function handleEnded() {
      releaseCamera();
      setCamera({ status: "error", message: "摄像头已断开，请重新开启。" });
    }

    function pauseCamera() {
      resumeRequested = false;
      sessionGate.current?.resetScene();
      releaseCamera();
      if (!disposed) setCamera({ status: "paused" });
    }

    function handleVisibility() {
      if (document.hidden) pauseCamera();
      else resumeCamera();
    }

    function resumeCamera() {
      if (!preview || disposed || document.hidden || opened) return;
      if (opening) {
        resumeRequested = true;
        return;
      }
      void startCamera(preview);
    }

    async function startCamera(element: HTMLVideoElement) {
      opening = true;
      const requestGeneration = generation;
      setCamera({ status: "starting" });
      setZoom(defaultZoom);
      setZoomChanging(false);
      try {
        const stream = await startRearCamera();
        if (disposed || document.hidden || generation !== requestGeneration) {
          stopCamera(stream);
          return;
        }

        opened = stream;
        for (const track of stream.getVideoTracks()) track.addEventListener("ended", handleEnded);
        element.srcObject = stream;
        await element.play();
        if (!disposed && generation === requestGeneration) {
          const [track] = stream.getVideoTracks();
          const nativeZoom = track ? getNativeZoom(track) : null;
          if (nativeZoom) setZoom({ mode: "native", ...nativeZoom });
          setCamera({ status: "ready" });
        }
      } catch (error) {
        if (disposed || generation !== requestGeneration) return;
        releaseCamera();
        setCamera({ status: "error", message: error instanceof Error ? error.message : "无法打开摄像头，请重试。" });
      } finally {
        opening = false;
        if (resumeRequested) {
          resumeRequested = false;
          resumeCamera();
        }
      }
    }

    document.addEventListener("visibilitychange", handleVisibility);
    window.addEventListener("pagehide", pauseCamera);
    window.addEventListener("pageshow", resumeCamera);
    queueMicrotask(() => { if (!disposed) handleVisibility(); });

    return () => {
      disposed = true;
      document.removeEventListener("visibilitychange", handleVisibility);
      window.removeEventListener("pagehide", pauseCamera);
      window.removeEventListener("pageshow", resumeCamera);
      releaseCamera();
    };
  }, [enabled, cameraAttempt]);

  function restartCamera() {
    setCaptureError("");
    sessionGate.current?.resetScene();
    setCameraAttempt((previous) => previous + 1);
  }

  async function changeZoom(value: number) {
    if (workflowBusy || camera.status !== "ready" || zoomRequest.current) return;
    zoomRevision.current++;
    sessionGate.current?.resetScene();
    if (zoom.mode === "digital") {
      setZoom({ ...zoom, value });
      return;
    }

    const { track, min, max, step } = zoom;
    const target = step ? Math.min(max, min + Math.round((value - min) / step) * step) : value;
    zoomRequest.current = track;
    setZoomChanging(true);
    const actual = await applyNativeZoom(track, target).catch(() => null);
    if (zoomRequest.current !== track) return;

    if (actual !== null && (Math.abs(actual - target) <= 0.001 || (actual - zoom.value) * Math.sign(target - zoom.value) > 0.001)) {
      setZoom({ ...zoom, value: actual });
    } else {
      // The camera may reject or ignore zoom constraints. Continue with the live stream.
      const base = actual ?? zoom.value;
      setZoom({ mode: "digital", base, value: Math.max(base, Math.min(base * MAX_DIGITAL_ZOOM, value)) });
    }
    zoomRequest.current = null;
    setZoomChanging(false);
  }

  function frameViewport(preview: HTMLVideoElement) {
    // Client sizes describe the viewport before the preview's CSS transform.
    const fit = split ? "contain" : "cover";
    return { width: preview.clientWidth, height: preview.clientHeight, fit } as const;
  }

  function getFingerprint(preview: HTMLVideoElement) {
    if (frameReader.current === undefined) frameReader.current = makeFrameReader();
    return frameReader.current?.(preview, digitalZoom, frameViewport(preview)) ?? null;
  }

  async function submitFrame(preview: HTMLVideoElement, gate: AutoScanGate, fingerprint: FrameFingerprint | null, manual?: ManualCaptureRequest) {
    if (holding || workflowBusy || captureLock.current || zoomRequest.current || sessionGate.current !== gate || !canReadFrame(preview)) return;

    const stream = preview.srcObject;
    const revision = zoomRevision.current;
    const generation = captureRevision.current;
    captureLock.current = true;
    setCapturing(true);
    setCaptureError("");
    let outcome: FrameOutcome | null = null;

    try {
      const editor = manual ? manual.action === "scan_editor" : editorCapture;
      const photo = await capturePhoto(preview, digitalZoom, frameViewport(preview), editor);
      if (generation !== captureRevision.current || revision !== zoomRevision.current || sessionGate.current !== gate || !preview.isConnected ||
          preview.srcObject !== stream || !canReadFrame(preview)) return;
      lastSubmittedFrame.current = fingerprint;
      outcome = await onFrame(photo, manual, questionId);
    } catch (error) {
      outcome = "retry";
      if (generation === captureRevision.current && sessionGate.current === gate) {
        setCaptureError(error instanceof Error ? error.message : "未能拍下取景画面，请重试。");
      }
    } finally {
      captureLock.current = false;
      const current = generation === captureRevision.current && revision === zoomRevision.current && sessionGate.current === gate;
      if (outcome && current) gate.complete(fingerprint, outcome, performance.now());
      if (manual) onManualScanFinished(manual.scanId, outcome ? undefined : "本次没有拍到画面，请保持横屏后重新点击。");
      if (preview.isConnected) setCapturing(false);
    }
  }

  const pollFrame = useEffectEvent(() => {
    const preview = video.current;
    const gate = sessionGate.current;
    if (!gate || holding || workflowBusy || (!manualCapture && (!control?.autoContinue || !questionId || !collecting))) return;
    if (!canReadFrame(preview)) {
      if (manualCapture) onManualScanFinished(manualCapture.scanId, "相机暂不可用。请让扫描端保持横屏、前台显示。");
      gate.resetObservation();
      return;
    }
    const canCapture = !detectBusy && !captureLock.current && !zoomRequest.current;
    const fingerprint = canCapture ? getFingerprint(preview) : null;
    if (manualCapture) {
      if (canCapture && lastManualScan.current !== manualCapture.scanId) {
        const { scanId } = manualCapture;
        lastManualScan.current = scanId;
        void submitFrame(preview, gate, fingerprint, manualCapture);
      }
      return;
    }
    const now = performance.now();
    if (fingerprint && gate.shouldScan(fingerprint, now, collecting)) {
      void submitFrame(preview, gate, fingerprint);
    }
  });

  useEffect(() => {
    if (!enabled || !running || autoPaused || holding || workflowBusy || camera.status !== "ready") return;
    const interval = window.setInterval(() => pollFrame(), FRAME_SAMPLE_MS);
    return () => window.clearInterval(interval);
  }, [enabled, running, autoPaused, holding, workflowBusy, camera.status]);

  // Remote and local clicks share one capture path. Never replay a click when
  // a disconnected camera comes back with a different scene.
  useEffect(() => {
    if (!manualCapture || lastManualScan.current === manualCapture.scanId) return;
    if (!enabled || !running || holding || workflowBusy || camera.status !== "ready" || document.hidden) {
      onManualScanFinished(manualCapture.scanId, "扫描端相机未就绪。请恢复取景后重新点击。");
      return;
    }
    pollFrame();
  }, [manualCapture, enabled, running, holding, workflowBusy, camera.status, onManualScanFinished]);

  function stopDetection() {
    sessionGate.current = null;
    setCaptureError("");
    onStop();
  }

  function exitScanner() {
    if (workflowBusy) return;
    sessionGate.current = null;
    onExit();
  }

  const reading = detectBusy || capturing;
  const ready = enabled && camera.status === "ready";
  const manualDisabled = !ready || reading || zoomChanging || workflowBusy;
  const statusText = (workflowBusy && workflowMessage) || (running && captureError) || message || (running
    ? reading ? "正在识别题目…" : "对准题面并保持画面稳定"
    : enabled ? "开始后点击拍摄首屏，翻页时可自动续扫" : "摄像头已关闭");

  return (
    <section className={split ? "scanner scanner-split" : "scanner"} aria-labelledby="scanner-title"
      onKeyDown={(event) => {
        if (event.key === "Escape" && !event.defaultPrevented) exitScanner();
      }}>
      <header className="scanner-header">
        <h1 id="scanner-title"><ScanLine size={23} aria-hidden="true" />{readingCode ? "看题" : "解题"}</h1>
        {ready && <CameraZoom value={zoom.value} minimum={zoom.mode === "native" ? zoom.min : zoom.base}
          maximum={zoom.mode === "native" ? zoom.max : zoom.base * MAX_DIGITAL_ZOOM}
          step={zoom.mode === "native" ? Math.max(ZOOM_INCREMENT, zoom.step) : ZOOM_INCREMENT}
          disabled={zoomChanging || workflowBusy} onChange={changeZoom} />}
        <div className="scanner-header-actions">
          <button type="button" className="scanner-button scanner-neutral scanner-key" aria-label="历史记录"
            aria-haspopup="dialog" title="历史记录" onClick={onOpenHistory}><History size={19} aria-hidden="true" /></button>
          <button type="button" className="scanner-button scanner-neutral scanner-display"
            aria-label={displayConnected ? "展示屏已连接" : "连接展示屏"} aria-haspopup="dialog"
            title={displayConnected ? "展示屏已连接" : "连接展示屏"} data-connected={displayConnected || undefined} onClick={onConnectDisplay}>
            <Monitor size={19} aria-hidden="true" />
          </button>
          {voiceAvailable && <button type="button" className="scanner-button scanner-neutral scanner-key" aria-label="语音设置"
            aria-haspopup="dialog" title="语音设置" onClick={onConfigureVoice}>
            {voiceEnabled ? <Volume2 size={19} aria-hidden="true" /> : <VolumeX size={19} aria-hidden="true" />}
          </button>}
          <button type="button" className="scanner-button scanner-neutral scanner-key" aria-label="设置 API 密钥"
            onClick={onConfigureKey} disabled={reading || workflowBusy}>
            <KeyRound size={19} aria-hidden="true" />
          </button>
          <button type="button" className="scanner-button scanner-neutral scanner-exit" aria-label="退出扫描" onClick={exitScanner} disabled={workflowBusy}>
            <X size={19} aria-hidden="true" /><span>退出</span>
          </button>
        </div>
      </header>

      <div className="scanner-viewfinder">
        <video ref={video} className="scanner-video" autoPlay muted playsInline aria-hidden="true"
          style={digitalZoom === 1 ? undefined : { transform: `scale(${digitalZoom})` }} />
        <div className="scanner-shade" aria-hidden="true" />
        <div className="scanner-landscape">
          {ready && !split && <div className="scanner-guides" aria-hidden="true"><i /><i /><i /><i /></div>}
          {!ready && (
            <div className="scanner-camera-state" role={enabled && camera.status === "error" ? "alert" : "status"}>
              {!enabled ? (
                <>
                  <Camera size={25} aria-hidden="true" />
                  <p>摄像头已关闭</p>
                </>
              ) : camera.status === "error" ? (
                <>
                  <CircleAlert size={25} aria-hidden="true" />
                  <p>{camera.message}</p>
                  <button type="button" className="scanner-button scanner-neutral" onClick={restartCamera} disabled={workflowBusy}>
                    <RotateCw size={18} aria-hidden="true" /> 重新开启摄像头
                  </button>
                </>
              ) : camera.status === "paused" ? (
                <>
                  <Camera size={25} aria-hidden="true" />
                  <p>摄像头已暂停</p>
                </>
              ) : (
                <>
                  <LoaderCircle size={25} className="scanner-spin" aria-hidden="true" />
                  <p>正在开启摄像头…</p>
                </>
              )}
            </div>
          )}
        </div>

        <div className="scanner-portrait">
          <Smartphone size={42} className="scanner-rotate-icon" aria-hidden="true" />
          <h2>请横置设备</h2>
          <p>{readingCode ? "横屏后可收录代码和说明，无需行号。" : "横屏后可检测题目。"}</p>
        </div>
      </div>

      <footer className="scanner-footer">
        {voiceMessage && <div className="scanner-voice-message">
          <span role="status">{voiceMessage}</span>
          <button type="button" className="scanner-button scanner-neutral" onClick={onTestVoice}>试播语音</button>
        </div>}
        <p className={`scanner-caption${workflowBusy ? " scanner-caption-paused" : running && captureError ? " scanner-caption-error" : ""}`} role="status">
          {statusText}
        </p>
        <div className={`scanner-controls${running ? " scanner-controls-collecting" : ""}`}>
          {running ? (
            <>
              {control && <CaptureControls scanner control={control} choice={choiceCapture}
                editorHasRows={editorHasFrames} failed={failed} disabled={manualDisabled || autoPaused}
                onClick={onClick} />}
              {holding && onAppendCode && <button type="button" className="scanner-button scanner-neutral"
                onClick={onAppendCode}>继续加录</button>}
              <button type="button" className={holding ? "scanner-button scanner-primary" : "scanner-button scanner-neutral"}
                disabled={!questionId} onClick={onNextQuestion}>下一题</button>
              <button type="button" className="scanner-button scanner-neutral scanner-stop" onClick={stopDetection}>
                <Square size={16} aria-hidden="true" /> 结束扫描
              </button>
            </>
          ) : (
            <button type="button" className="scanner-button scanner-primary scanner-start"
              onClick={() => { if (!workflowBusy && window.matchMedia("(orientation: landscape)").matches) onStart(); }}
              disabled={workflowBusy || (enabled && !ready)}>
              <ScanLine size={18} aria-hidden="true" /> 开始扫描
            </button>
          )}
        </div>
      </footer>
    </section>
  );
}
