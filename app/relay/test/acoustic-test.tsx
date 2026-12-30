"use client";

import { useEffect, useState } from "react";
import { AudioLines, LoaderCircle, Mic, RefreshCw, ShieldCheck, Square, Trash2, Volume2 } from "lucide-react";
import { Draft } from "../draft";
import { ShareDisplay } from "../share-display";
import type { useRelay, Device } from "../use-relay";
import room from "../room.module.css";
import s from "./test.module.css";

function Timer() {
  const [elapsed, setElapsed] = useState(0);
  useEffect(() => {
    const start = performance.now();
    const timer = window.setInterval(() => setElapsed(Math.min(25, (performance.now() - start) / 1000)), 100);
    return () => window.clearInterval(timer);
  }, []);
  return <span>{elapsed.toFixed(1)} / 25 秒</span>;
}

function options(devices: Device[], online: boolean) {
  if (!devices.length) return <option value="">{online ? "未检测到设备" : "等待连接"}</option>;
  return devices.map(d => <option key={d.id} value={d.id}>{d.name}{d.default ? "（默认）" : ""}</option>);
}

function Levels({ metrics }: { metrics: NonNullable<ReturnType<typeof useRelay>["metrics"]> }) {
  const { noise, signal, peak } = metrics;
  const above = signal - noise;
  return (
    <>
      <dl className={s.levels}>
        <div><dt>环境底噪</dt><dd>{noise.toFixed(1)} dBFS</dd></div>
        <div><dt>回放时电平</dt><dd>{signal.toFixed(1)} dBFS</dd></div>
        <div><dt>相对底噪增量</dt><dd>{above > 0 ? "+" : ""}{above.toFixed(1)} dB</dd></div>
        <div><dt>收音峰值</dt><dd>{peak.toFixed(1)} dBFS</dd></div>
      </dl>
      <p className={s.details}>增量为回放时的较高电平与环境底噪之差，仅供比较不同音量或摆放位置。环境中的其他声音也会影响结果。</p>
      {peak >= -1 ? <p className={s.advice}>收音峰值接近上限，可能失真。请稍微降低扬声器音量后重试。</p> :
        above < 6 && <p className={s.advice}>回放时电平与底噪接近。试着降低背景噪声，或把麦克风移近扬声器。</p>}
    </>
  );
}

export default function AcousticTest({ relay }: { relay: ReturnType<typeof useRelay> }) {
  const { connection, phase, devices, outputs, recording, metrics, turns } = relay;
  const [micId, setMicId] = useState("");
  const [outputId, setOutputId] = useState("");
  const [operation, setOperation] = useState<"record" | "test">("record");
  const [listen, setListen] = useState<"auto" | "en" | "zh">("auto");
  const [language, setLanguage] = useState<"en" | "zh">("en");
  const mics = devices.filter(d => d.kind === "mic");
  const mic = micId ? mics.find(d => d.id === micId) : mics.find(d => d.default) ?? mics[0];
  const output = outputId ? outputs.find(d => d.id === outputId) : outputs.find(d => d.default) ?? outputs[0];
  const online = connection === "ready";
  const busy = phase !== "idle";
  const recordingNow = phase === "recording";
  const testing = busy && operation === "test";
  const activeMic = recordingNow || phase === "calibrating" || phase === "playing";
  const status = connection === "connecting" ? "正在连接本机" :
    !online ? "本机未连接" :
    recordingNow ? "正在录制问题" :
    phase === "loading" ? testing ? "正在加载本地模型" : "正在打开麦克风" :
    phase === "calibrating" ? "正在测量底噪，请保持安静" :
    phase === "playing" ? "正在外放和收音，请保持安静" :
    phase === "analyzing" ? turns.length ? "正在生成回答" : "正在识别外放内容" :
    phase === "stopping" ? "正在停止" :
    relay.error ? "请检查提示" : turns.at(-1)?.answer ? "已完成回答" :
    metrics ? "已完成收音" : recording ? "录音已就绪" : "本机就绪";

  function record() {
    if (!mic) return;
    setOperation("record");
    setMicId(mic.id);
    relay.record(mic.id);
  }

  function test() {
    if (!output) return;
    setOperation("test");
    relay.test(output.id, listen, language);
  }

  return (
    <main className={room.room}>
      <div className={room.title}>
        <h1>麦克风灵敏度测试</h1>
      </div>
      <p className={s.intro}>用本机扬声器模拟另一台电脑的外放。Relay 只转写麦克风第二次收到的声音。</p>
      <div className={s.toolbar}>
        <span className={room.status} role="status" data-on={online} data-active={activeMic}>
          {busy && !activeMic ? <LoaderCircle className="spinner" size={16} /> : <i />}{status}
        </span>
        <div className={room.meter} role="meter" aria-label="麦克风音量" aria-valuemin={0}
          aria-valuemax={100} aria-valuenow={Math.round(relay.level * 100)}>
          {Array.from({ length: 18 }, (_, i) => <i key={i} data-lit={relay.level * 18 > i} />)}
        </div>
        {!busy && connection !== "unsupported" && <button type="button" disabled={connection === "connecting"}
          onClick={relay.refresh}><RefreshCw size={15} />{online ? "刷新设备" : "重新连接"}</button>}
      </div>
      {connection === "unsupported" && <p className={s.advice}>请在运行 Relay 的 Windows 电脑上打开本地测试页。</p>}
      {relay.error && <p className={s.advice} role="alert">{relay.error}</p>}

      <div className={s.steps}>
        <section className={s.panel} data-current={recordingNow || !recording}>
          <h2><span>1</span>录制问题</h2>
          <p>对着麦克风问一个问题，最长 25 秒。这段录音用于外放和校验收音。</p>
          <label>物理麦克风
            <select disabled={busy || !!recording || !mics.length} value={mic?.id ?? ""}
              onChange={e => setMicId(e.target.value)}>
              {!mic && !!mics.length && <option value="" disabled>原麦克风已断开</option>}
              {options(mics, online)}
            </select>
          </label>
          <div className={s.info}>
            {recordingNow ? <Timer /> : recording
              ? <span>已录 {recording.seconds.toFixed(1)} 秒 · 峰值 {recording.peak.toFixed(1)} dBFS</span>
              : <span>首次录音不会生成转写或回答。</span>}
          </div>
          <div className={s.buttons}>
            {recordingNow ? <button type="button" className={s.stop} onClick={relay.finishRecording}>
              <Square size={14} fill="currentColor" />结束录制
            </button> : <button type="button" className={recording ? undefined : s.start}
              disabled={!online || !mic || busy} onClick={record}>
              <Mic size={17} />{recording ? "重新录制" : "开始录制"}
            </button>}
            {!!recording && !busy && <button type="button" onClick={relay.clear}>
              <Trash2 size={16} />清空
            </button>}
          </div>
        </section>
        <section className={s.panel} data-current={!!recording && !recordingNow}>
          <h2><span>2</span>外放并重新收音</h2>
          <p>请选择听得见的扬声器，摘下耳机。测试时先测底噪，再用同一支麦克风收音，请保持安静。</p>
          <label>扬声器
            <select disabled={busy || !outputs.length} value={output?.id ?? ""} onChange={e => setOutputId(e.target.value)}>
              {!output && !!outputs.length && <option value="" disabled>原扬声器已断开</option>}
              {options(outputs, online)}
            </select>
          </label>
          <div className={s.languages}>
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
          </div>
          <div className={s.buttons}>
            {testing ? <button type="button" className={s.stop} disabled={phase === "stopping"} onClick={relay.stop}>
              <Square size={14} fill="currentColor" />停止测试
            </button> : <button type="button" className={s.start} disabled={!online || !recording || !mic || !output || busy}
              onClick={test}>
              <Volume2 size={18} />{metrics ? "再次外放并测试" : "外放并测试"}
            </button>}
          </div>
        </section>
      </div>

      <section className={s.panel} aria-label="检测结果">
        <h2><span>3</span>检测结果</h2>
        {metrics && <Levels metrics={metrics} />}
        {relay.partial && <p className={room.partial}>{relay.partial}</p>}
        {turns.map(turn => <article key={turn.id} className={s.result}>
          <h3>二次收音转写与参考回答{turn.source && <small>{turn.source === "card" ? "Relay 题库" : "Qwen · 本地生成"}</small>}</h3>
          {turn.question || turn.pending || turn.answer ? <Draft turn={turn} /> : <p>{turn.text}</p>}
        </article>)}
        {!turns.length && !relay.partial && <div className={s.wait} role="status">
          <AudioLines size={23} />
          {testing ? status : relay.error ? "请根据上方提示调整设备后重试。" : metrics
            ? "没有可用的转写。请确认扬声器能出声，检查麦克风是否静音，再试一次。"
            : "完成外放测试后，这里会显示收音电平、转写和参考回答。"}
        </div>}
      </section>
      <ShareDisplay relay={relay} selected={turns.at(-1)?.id ?? null} status={status} />
      <p className={room.privacy}><ShieldCheck size={16} />录音仅暂存在本机内存。清空后可更换麦克风重新测试。</p>
    </main>
  );
}
