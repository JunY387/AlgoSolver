"use client";

import { useEffect, useRef, useState } from "react";
import { ArrowLeft, Camera, CameraOff, Link2, LoaderCircle, ShieldCheck, Unplug, Video } from "lucide-react";
import { createPeer, gatherSdp, pairRequest } from "../pair/peer";
import { createCaptureSession, initial } from "./session";
import styles from "../relay.module.css";
import s from "./capture.module.css";

async function getCamera() {
  if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
    throw new Error("浏览器无法使用摄像头，请在手机浏览器中打开 HTTPS 收录端链接。");
  }
  try {
    return await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: { facingMode: { ideal: "environment" }, width: { ideal: 1920 }, height: { ideal: 1080 } },
    });
  } catch (error) {
    if (error instanceof Error && error.name === "NotAllowedError") {
      throw new Error("未获得摄像头权限。请允许浏览器使用摄像头，或选择仅连接。");
    }
    throw new Error("无法打开摄像头。请检查设备是否可用，并关闭其他占用摄像头的程序。");
  }
}

function Preview({ stream, paused }: { stream: MediaStream; paused: boolean }) {
  const ref = useRef<HTMLVideoElement>(null);
  useEffect(() => {
    const video = ref.current!;
    video.srcObject = stream;
    return () => { video.srcObject = null; };
  }, [stream]);

  useEffect(() => {
    if (paused) return;
    // A wake lock is released by the browser on backgrounding. Request it
    // again on return without reopening or remounting the camera.
    void ref.current?.play().catch(() => {});
    let released = false;
    let lock: WakeLockSentinel | undefined;
    navigator.wakeLock?.request("screen").then(result => {
      if (released) void result.release();
      else lock = result;
    }).catch(() => {});
    return () => {
      released = true;
      void lock?.release();
    };
  }, [paused, stream]);
  return <video className={s.preview} ref={ref} aria-label="本机摄像头预览" autoPlay muted playsInline />;
}

export default function Capture() {
  const [code, setCode] = useState("");
  const [state, setState] = useState(initial);
  const session = useRef<ReturnType<typeof createCaptureSession> | null>(null);
  const { phase, stream, opening, paused, reconnecting, algo, live, message } = state;
  const idle = phase === "idle";
  const paired = phase === "connected";

  useEffect(() => {
    const hide = () => session.current?.close("已离开收录页面，请重新配对。");
    const visibility = () => session.current?.setVisible(!document.hidden);
    window.addEventListener("pagehide", hide);
    document.addEventListener("visibilitychange", visibility);
    return () => {
      window.removeEventListener("pagehide", hide);
      document.removeEventListener("visibilitychange", visibility);
      session.current?.close();
    };
  }, []);

  function connect(withCamera: boolean) {
    if (session.current || code.length !== 6) return;
    session.current = createCaptureSession(code, { createPeer, gatherSdp, pairRequest, getCamera }, next => {
      if (next.phase === "idle") session.current = null;
      if (next.phase === "connected") setCode("");
      setState(next);
    });
    session.current.setVisible(!document.hidden);
    void session.current.connect(withCamera);
  }

  const status = opening ? "正在开启摄像头" : !paired ? "正在配对" : reconnecting ? "连接恢复中" :
    paused ? "摄像头暂时暂停" : live ? "正在传送画面" : !stream ? "摄像头已关闭" :
    algo && message ? "等待重试" : algo ? "正在切换画面" : "摄像头已开 · 待命";

  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <div className={styles.bar}>
          <div className={styles.brand}><span><Camera size={23} /></span>Relay</div>
          {idle && <a href="/relay" className={styles.back}><ArrowLeft size={16} />去展示端</a>}
        </div>
      </header>
      <main className={s.main} data-preview={!!stream}>
        <h1>Relay 收录端</h1>
        {idle ? (
          <form className={s.panel} onSubmit={event => { event.preventDefault(); connect(true); }}>
            <label htmlFor="capture-code">输入展示端的六位配对码</label>
            <input id="capture-code" inputMode="numeric" pattern="[0-9]{6}" autoComplete="one-time-code"
              placeholder="000000" required value={code}
              onChange={event => setCode(event.target.value.normalize("NFKC").replace(/\D/g, "").slice(0, 6))} />
            <p>两台设备需连接同一局域网。首次配对后请保持此页在前台，摄像头将持续开启。之后只需操作展示端，切到 Algo Solver 时自动传送画面。</p>
            <button type="submit" className={s.primary} disabled={code.length !== 6}>
              <Camera size={18} />开启摄像头并连接
            </button>
            <button type="button" disabled={code.length !== 6} onClick={() => connect(false)}>
              <Link2 size={18} />仅测试连接（不开相机）
            </button>
          </form>
        ) : (
          <section className={s.panel} aria-label="收录状态">
            <div className={s.head} role="status">
              <strong>{paired ? (algo ? "Algo Solver" : "Relay") + " · 已连接" : "连接展示端"}</strong>
              <span data-live={live}>
                {!paired || opening ? <LoaderCircle className="spinner" size={16} /> : live ?
                  <Video size={17} /> : stream ? <Camera size={16} /> : <CameraOff size={16} />}
                {status}
              </span>
            </div>
            {stream && <Preview stream={stream} paused={paused} />}
            <p>{!paired ? "请保持收录端和展示端页面打开。" : reconnecting ? "正在尝试恢复原连接，请保持此页打开。" :
              paused ? "画面已暂停，恢复后将自动继续。" : !stream ?
              (algo ? "展示端正在等待题目画面。开启相机后将立即传送。" : "相机关闭时，展示端无法接收画面。") :
              algo ? "将镜头对准题目，尽量让文字清晰完整。展示端返回 Relay 后会停止传送。"
                : "仅在本机预览。展示端可随时切换，无需再次开相机或输入配对码。"}</p>
            <div className={s.actions}>
              {paired && (stream || opening ?
                <button type="button" onClick={() => session.current?.stopCamera()}>
                  <CameraOff size={17} />{opening ? "取消开启" : "关闭摄像头"}
                </button> :
                <button type="button" className={s.primary} onClick={() => void session.current?.openCamera()}>
                  <Camera size={17} />{algo ? "开启并传送画面" : "开启摄像头"}
                </button>)}
              <button type="button" className={s.disconnect} onClick={() => session.current?.close()}>
                <Unplug size={17} />{paired ? "断开连接" : "取消配对"}
              </button>
            </div>
          </section>
        )}
        {message && <p className={s.message} role="alert">{message}</p>}
        <p className={s.note}>
          <ShieldCheck size={17} />
          本机不收音。请在获得同意后拍摄练习题，识别时题目截图会发送给 OpenAI。切到后台会暂停画面，回到前台自动恢复。要结束采集，请关闭摄像头或断开连接。
        </p>
      </main>
    </div>
  );
}
