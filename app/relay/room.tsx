"use client";

import { lazy, memo, Suspense, useState } from "react";
import {
  AudioLines, BookOpen, ChevronRight, Lightbulb, LoaderCircle, Mic,
  Play, RefreshCw, ShieldCheck, Square, Trash2, Volume2,
} from "lucide-react";
import { Draft } from "./draft";
import { ShareDisplay } from "./share-display";
import Practice from "./practice";
import { CameraControls, useCameraPair } from "./pair/controls";
import type { useRelay, Turn } from "./use-relay";
import styles from "./relay.module.css";
import s from "./room.module.css";

const Solver = memo(lazy(async () => ({ default: (await import("./solver/panel")).SolverPanel })));

export default function RelayRoom({ relay }: { relay: ReturnType<typeof useRelay> }) {
  const pair = useCameraPair();
  const { active: solving, state: camera } = pair;
  const { phase, connection, turns, devices } = relay;
  const [practice, setPractice] = useState(false);
  const [chosen, setChosen] = useState("");
  const [listen, setListen] = useState<"auto" | "en" | "zh">("auto");
  const [language, setLanguage] = useState<"en" | "zh">("en");
  const [demo, setDemo] = useState(false);
  const [selected, setSelected] = useState<number | null>(null);
  const busy = phase !== "idle";
  const online = connection === "ready";
  const device = chosen ? devices.find(d => d.id === chosen) : devices.find(d => d.default) ?? devices[0];
  const latest = turns.findLast(t => t.question || t.pending);
  const current = turns.find(t => t.id === selected) ?? latest;
  const local = connection !== "unsupported";
  const showPractice = !local || practice;

  function start(sample: boolean) {
    const source = sample ? "sample" : device?.id;
    if (!source) return;
    setSelected(null);
    setDemo(sample);
    if (!sample) setChosen(source);
    relay.start(source, sample ? "en" : listen, language);
  }

  function select(turn: Turn) {
    if (!turn.question && !turn.pending && !turn.answer) relay.ask(turn.id);
    setSelected(turn.id === latest?.id ? null : turn.id);
  }

  const status = phase === "loading" ? "正在加载本地模型" :
    phase === "stopping" ? "正在停止" :
    phase === "listening" ? (demo ? "正在测试样例" : "正在收音") :
    connection === "connecting" ? "正在连接本机" : !online ? "本机未连接" :
    turns.length ? "已停止" : "本机就绪";

  return (
    <main className={s.room}>
      {local && !solving && <nav className={s.tabs} aria-label="练习方式">
        <button type="button" aria-pressed={!practice} onClick={() => setPractice(false)}>
          <AudioLines size={17} />实时收音
        </button>
        <button type="button" aria-pressed={practice} disabled={busy}
          title={busy ? "请先停止收音" : undefined} onClick={() => {
            if (relay.sharing) relay.share(false);
            setPractice(true);
          }}>
          <BookOpen size={17} />语音题库
        </button>
        {busy || camera.phase !== "idle" ? <button disabled title="请先停止收音并断开收录端"><Volume2 size={17} />灵敏度测试</button>
          : <a href="/relay/test"><Volume2 size={17} />灵敏度测试</a>}
      </nav>}
      <div className={s.title} data-sticky={solving && camera.phase === "paired"}>
        <h1>{solving ? "Algo Solver" : "Relay 展示端"}</h1>
        {local && <span role="status" className={s.status} data-on={online} data-active={busy}>
          {phase === "loading" ? <LoaderCircle className="spinner" size={16} /> : <i />}{status}
          {solving && busy && <button type="button" disabled={phase === "stopping"} onClick={relay.stop}>
            <Square size={12} fill="currentColor" />{demo ? "停止测试" : "停止收音"}
          </button>}
        </span>}
        <CameraControls pair={pair} />
      </div>
      {pair.opened && <div hidden={!solving}>
        <Suspense fallback={<p role="status">正在加载 Algo Solver…</p>}>
          <Solver active={solving} paired={camera.phase === "paired"}
            stream={solving && camera.phase === "paired" ? camera.stream : null} />
        </Suspense>
      </div>}
      {showPractice ? (
        <section hidden={solving} className={styles.main}>
          <h1>英语模拟面试</h1>
          <p>选择一个场景，听完英文提问后试着用英语回答，再听下一句。</p>
          <Practice paused={solving} />
          <p className={styles.note}>仅供模拟练习。题库播放预录语音，不录制回答。</p>
        </section>
      ) : (
        <div hidden={solving}>
          <p className={s.intro}>将本机麦克风靠近另一台电脑的扬声器。对方正常外放即可，转写和参考回答会显示在这里。</p>
          <section className={s.settings} aria-label="收音设置">
            <div className={s.controls}>
              <label>
                <span><Mic size={16} />本机物理麦克风</span>
                <select disabled={busy || !devices.length} value={device?.id ?? ""} onChange={e => setChosen(e.target.value)}>
                  {!devices.length && <option value="">{online ? "未找到麦克风" : "等待连接"}</option>}
                  {!device && !!devices.length && <option value="" disabled>原麦克风已断开，请重新选择</option>}
                  {devices.map(d => (
                    <option key={d.id} value={d.id}>{d.name}{d.default ? "（默认）" : ""}</option>
                  ))}
                </select>
              </label>
              <label>转写语言
                <select disabled={busy} value={listen} onChange={e => setListen(e.target.value as typeof listen)}>
                  <option value="auto">自动识别</option><option value="en">英语</option><option value="zh">中文</option>
                </select>
              </label>
              <label>回答语言
                <select disabled={busy} value={language} onChange={e => setLanguage(e.target.value as typeof language)}>
                  <option value="en">英语</option><option value="zh">中文</option>
                </select>
              </label>
              {busy ? <button type="button" className={s.stop} onClick={relay.stop} disabled={phase === "stopping"}>
                <Square size={14} fill="currentColor" />{demo ? "停止测试" : "停止收音"}
              </button> : <button type="button" className={s.start} disabled={!online || !device} onClick={() => start(false)}>
                <AudioLines size={18} />开始收音
              </button>}
            </div>
            <div className={s.tools}>
              <div className={s.meter} aria-label="输入音量" role="meter" aria-valuemin={0} aria-valuemax={100}
                aria-valuenow={Math.round(relay.level * 100)}>
                {Array.from({ length: 18 }, (_, i) => <i key={i} data-lit={relay.level * 18 > i} />)}
              </div>
              <span className={s.hint}>{phase === "loading" ? "首次加载约需十秒，加载完成后开始。"
                : busy && demo ? "样例测试不打开音频设备。" : busy ? "停顿后识别提问并自动回答。"
                : turns.length ? "开始新练习会清空本轮记录。"
                : online && !device ? "请连接麦克风并刷新设备。"
                : "点击开始收音后，麦克风会收录周围的声音。"}</span>
              {!busy && <>
                <button type="button" onClick={relay.refresh} disabled={connection === "connecting"}>
                  <RefreshCw size={14} />{online ? "刷新设备" : "重新连接"}
                </button>
                <button type="button" disabled={!online} onClick={() => start(true)}>
                  <Play size={14} />{relay.personalized ? "试答自我介绍" : "内置样例"}
                </button>
              </>}
            </div>
            {(relay.error || connection === "offline") && <p role="alert" className={s.error}>
              {relay.error} {connection === "offline" && "请在 Windows 上安装 Relay 本机服务并重启 npm run dev。"}
            </p>}
          </section>
          <div className={s.panes}>
            <section>
              <div className={s.head}>
                <h2><AudioLines size={19} />实时转写</h2>
                {!busy && turns.length > 0 && <button type="button" onClick={relay.clear}><Trash2 size={14} />清空记录</button>}
              </div>
              <div className={s.scroll}>
                {relay.partial && <p className={s.partial}>{relay.partial}</p>}
                {!turns.length && !relay.partial && <div className={s.empty}>
                  <AudioLines size={34} /><strong>{busy ? "等待语音" : "等待开始收音"}</strong>
                  <span>语音会按停顿分段，最新一句显示在顶部。</span>
                </div>}
                {[...turns].reverse().map(turn => (
                  <button className={s.turn} key={turn.id} type="button" aria-pressed={current?.id === turn.id}
                    disabled={!turn.question && !turn.answer && !turn.pending && (phase !== "listening" || demo)}
                    onClick={() => select(turn)}>
                    <span>{turn.text}</span>
                    <small>{turn.question || turn.answer || turn.pending ? "提问" : busy && !demo ? "点击回答" : "转写"}<ChevronRight size={14} /></small>
                  </button>
                ))}
              </div>
            </section>
            <section>
              <div className={s.head}>
                <h2><Lightbulb size={19} />参考回答</h2>
                {selected !== null && latest && current !== latest
                  ? <button type="button" onClick={() => setSelected(null)}>回到最新</button>
                  : current?.source && <small>{current.source === "card" ? "Relay 题库" : "Qwen · 本地生成"}</small>}
              </div>
              <div className={s.scroll} key={current?.id ?? 0}>
                {current ? <Draft turn={current} /> : <div className={s.empty}>
                  <Lightbulb size={34} /><strong>识别到提问后自动回答</strong>
                  <span>收音时也可以点击任意一句转写来获取回答。</span>
                </div>}
              </div>
            </section>
          </div>
          <ShareDisplay relay={relay} selected={current?.id ?? null} status={status} />
          <p className={s.privacy}><ShieldCheck size={16} />仅供模拟面试。收音前请征得参与者同意。语音转写与口头问题的回答仅在本机处理。
            {relay.backend && <span>Whisper · Qwen · {relay.backend}</span>}
          </p>
        </div>
      )}
    </main>
  );
}
