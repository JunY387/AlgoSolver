"use client";

import { useState } from "react";
import {
  AudioLines, BookOpen, ChevronRight, Lightbulb, LoaderCircle, Mic,
  MonitorSpeaker, Play, RefreshCw, ShieldCheck, Square, Trash2,
} from "lucide-react";
import Practice from "./practice";
import { useRelay, type Turn } from "./use-relay";
import styles from "./relay.module.css";
import s from "./room.module.css";

function Draft({ turn }: { turn: Turn }) {
  return (
    <div key={turn.id} className={s.draft}>
      <p className={s.prompt}>{turn.text}</p>
      {turn.answer.split("```").map((block, i) => {
        if (!block) return null;
        if (i % 2) return <pre key={i}><code>{block.replace(/^[\w+#.-]*\n/, "")}</code></pre>;
        return <div className={s.prose} key={i}>{block.trim().split(/(\*\*[^*]+\*\*|`[^`]+`)/g).map((part, j) =>
          part.startsWith("**") && part.endsWith("**") ? <strong key={j}>{part.slice(2, -2)}</strong> :
          part.startsWith("`") && part.endsWith("`") ? <code key={j}>{part.slice(1, -1)}</code> : part
        )}</div>;
      })}
      {turn.pending ? <span className={s.working}><LoaderCircle className="spinner" size={16} />正在生成回答</span>
        : !turn.answer && <span className={s.muted}>本次生成已停止。</span>}
    </div>
  );
}

export default function RelayRoom() {
  const relay = useRelay();
  const { phase, connection, turns, devices } = relay;
  const [practice, setPractice] = useState(false);
  const [chosen, setChosen] = useState("");
  const [listen, setListen] = useState<"auto" | "en" | "zh">("auto");
  const [language, setLanguage] = useState<"en" | "zh">("en");
  const [demo, setDemo] = useState(false);
  const [selected, setSelected] = useState<number | null>(null);
  const busy = phase !== "idle";
  const online = connection === "ready";
  const device = devices.find(d => d.id === chosen)
    ?? devices.find(d => d.kind === "system" && d.default) ?? devices.find(d => d.default) ?? devices[0];
  const latest = turns.findLast(t => t.question || t.pending);
  const current = turns.find(t => t.id === selected) ?? latest;
  const local = connection !== "unsupported";
  const showPractice = !local || practice;

  function start(sample: boolean) {
    setSelected(null);
    setDemo(sample);
    relay.start(sample ? "sample" : device.id, sample ? "en" : listen, language);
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
      {local && <nav className={s.tabs} aria-label="练习方式">
        <button type="button" aria-pressed={!practice} onClick={() => setPractice(false)}>
          <AudioLines size={17} />实时练习
        </button>
        <button type="button" aria-pressed={practice} disabled={busy}
          title={busy ? "请先停止收音" : undefined} onClick={() => setPractice(true)}>
          <BookOpen size={17} />语音题库
        </button>
      </nav>}
      {showPractice ? (
        <section className={styles.main}>
          <h1>英语模拟面试</h1>
          <p>选择一个场景，听完英文提问后试着用英语回答，再听下一句。</p>
          <Practice />
          <p className={styles.note}>仅供模拟练习。题库播放预录语音，不录制回答。</p>
        </section>
      ) : (
        <>
          <div className={s.title}>
            <h1>实时模拟面试</h1>
            <span role="status" className={s.status} data-on={online} data-active={busy}>
              {phase === "loading" ? <LoaderCircle className="spinner" size={16} /> : <i />}{status}
            </span>
          </div>
          <section className={s.settings} aria-label="收音设置">
            <div className={s.controls}>
              <label>
                <span>{device?.kind === "mic" ? <Mic size={16} /> : <MonitorSpeaker size={16} />}声音来源</span>
                <select disabled={busy || !devices.length} value={device?.id ?? ""} onChange={e => setChosen(e.target.value)}>
                  {!devices.length && <option value="">{online ? "没有可用设备" : "等待连接"}</option>}
                  {["system", "mic"].map(kind => (
                    <optgroup key={kind} label={kind === "system" ? "系统声音" : "麦克风"}>
                      {devices.filter(d => d.kind === kind).map(d => (
                        <option key={d.id} value={d.id}>
                          {kind === "system" ? "系统声音" : "麦克风"} · {d.name}{d.default ? "（默认）" : ""}
                        </option>
                      ))}
                    </optgroup>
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
                : turns.length ? "开始新练习会清空本轮记录。" : "没有音源时可用内置语音测试。"}</span>
              {!busy && <>
                <button type="button" onClick={relay.refresh} disabled={connection === "connecting"}>
                  <RefreshCw size={14} />{online ? "刷新设备" : "重新连接"}
                </button>
                <button type="button" disabled={!online} onClick={() => start(true)}>
                  <Play size={14} />样例测试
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
          <p className={s.privacy}><ShieldCheck size={16} />仅供模拟面试。请在对方同意后收音。音频和转写在本机处理，不保存录音。
            {relay.backend && <span>Whisper · Qwen · {relay.backend}</span>}
          </p>
        </>
      )}
    </main>
  );
}
