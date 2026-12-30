"use client";

import { ArrowLeft, Camera, CameraOff, CodeXml, ExternalLink, Link2Off, RefreshCw, Smartphone } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { connectDisplay, type PairState } from "./display";
import s from "./controls.module.css";

export function useCameraPair() {
  const [state, setState] = useState<PairState>({ phase: "idle" });
  const [active, setActive] = useState(false);
  const link = useRef<ReturnType<typeof connectDisplay> | null>(null);

  useEffect(() => {
    function end() {
      link.current?.close();
      link.current = null;
      setActive(false);
    }
    window.addEventListener("pagehide", end);
    return () => {
      window.removeEventListener("pagehide", end);
      link.current?.close();
    };
  }, []);

  function begin(origin: string) {
    link.current?.close();
    link.current = connectDisplay(origin, setState);
    link.current.setMode(active);
  }

  function toggle() {
    link.current?.setMode(!active);
    setActive(!active);
  }

  function end() {
    link.current?.close();
    link.current = null;
    setState({ phase: "idle" });
  }
  return { state, begin, active, toggle, end, retryVideo: () => link.current?.retryVideo() };
}

export function CameraControls({ pair }: { pair: ReturnType<typeof useCameraPair> }) {
  const { state, active, begin, end, toggle } = pair;
  const [origin, setOrigin] = useState("");
  const [address, setAddress] = useState("");
  const [invalid, setInvalid] = useState(false);
  const paired = state.phase === "paired";
  const pending = !paired && state.phase !== "idle";
  const detail = pending || (state.phase === "idle" && state.error);
  const local = typeof window !== "undefined" && ["localhost", "127.0.0.1"].includes(window.location.hostname);

  function start(site: string) {
    setInvalid(false);
    setOrigin(site);
    begin(site);
  }

  return (
    <section className={s.wrap} aria-label="摄像头收录">
      {active && <button type="button" className={s.back} onClick={toggle}>
        <ArrowLeft size={17} />返回 Relay
      </button>}
      <div className={s.line} data-solving={active}>
        {active && state.phase === "idle" && <span className={s.hint}>相机扫描请先配对收录端</span>}
        {paired ? <>
          <span role="status" className={s.state} data-live={state.camera === "live"}>
            {state.camera === "off" ? <CameraOff size={16} /> : <Camera size={16} />}
            {state.camera === "reconnecting" ? "收录端连接恢复中…" :
              "收录端已连接 · " + (state.camera === "off" ? "相机未开" : state.camera === "paused" ? "画面暂停" :
                state.camera === "retry" ? "传送中断" : state.camera === "live" ? "画面传输中" :
                  active ? "等待画面" : "相机已开，待命中")}
          </span>
          {state.camera === "retry" && <button type="button" onClick={pair.retryVideo}>
            <RefreshCw size={15} />重试传送
          </button>}
          <button type="button" className={s.disconnect} onClick={end}>
            <Link2Off size={15} />断开收录端
          </button>
        </> : pending ? <button type="button" onClick={end}>取消配对</button>
          : <button type="button" onClick={() => start(origin)}><Smartphone size={17} />配对收录端</button>}
        {!active && <button type="button" className={s.switch} onClick={toggle}>
          <CodeXml size={18} />切到 Algo Solver
        </button>}
      </div>
      {!paired && detail && <div className={s.details}>
        <div className={s.info}>
          {state.phase === "waiting" && <>
            <div className={s.code}>
              <span>收录端配对码</span>
              <output aria-label="收录端配对码">{state.code}</output>
              <button type="button" onClick={() => start(origin)} aria-label="刷新配对码"><RefreshCw size={16}/></button>
            </div>
            <div>
              <p>{local && !origin ? "本机测试请在新窗口打开 " : "用同一局域网的设备打开 "}
                <a target="_blank" rel="noopener noreferrer" href={origin + "/relay/capture"}>
                  {origin || window.location.origin}/relay/capture <ExternalLink size={13} />
                </a>，5 分钟内输入此码。</p>
              <p>首次选「开启摄像头并连接」。配对成功后无需再输码，切到 Algo Solver 时自动传送画面。</p>
            </div>
          </>}
          {state.phase === "preparing" && <span role="status">正在生成配对码…</span>}
          {state.phase === "connecting" && <span role="status">收录端已匹配，正在建立直连…</span>}
          {state.phase === "idle" && state.error && <>
            <p className={s.error} role="alert">{state.error}</p>
            <button type="button" onClick={end}>关闭提示</button>
          </>}
        </div>
        {state.phase !== "connecting" && local && <details className={s.site}>
          <summary>{origin ? "配对站点 · " + origin : "当前为本机测试 · 用另一台设备配对"}</summary>
          <p>本机地址只能在这台电脑打开。跨设备时，请填写已部署此版本的 HTTPS 站点，再在另一台设备打开该站的 /relay/capture。</p>
          <form onSubmit={e => {
            e.preventDefault();
            try {
              const site = new URL(address);
              if (site.protocol !== "https:" || site.username || site.password) throw new Error();
              start(site.origin);
            } catch { setInvalid(true); }
          }}>
            <input type="url" aria-label="已部署的 Relay 站点" value={address} required
              placeholder="https://…" onChange={e => setAddress(e.target.value)} />
            <button type="submit">用此站点配对</button>
            {origin && <button type="button" onClick={() => start("")}>改用本机</button>}
          </form>
          {invalid && <p role="alert" className={s.error}>请输入可信的 HTTPS 站点地址。</p>}
        </details>}
      </div>}
      {active && paired && state.camera === "off" &&
        <p className={s.tip}>请在收录端开启摄像头，将镜头对准题目。</p>}
    </section>
  );
}
