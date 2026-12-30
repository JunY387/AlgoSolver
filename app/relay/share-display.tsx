"use client";

import { useEffect, useRef } from "react";
import { ExternalLink, Monitor } from "lucide-react";
import type { useRelay } from "./use-relay";
import s from "./share-display.module.css";

type Props = { relay: ReturnType<typeof useRelay>; selected: number | null; status: string };

export function ShareDisplay({ relay, selected, status }: Props) {
  const { sharing, turns, partial, publish } = relay;
  const snapshot = useRef({ status, selected, turns, partial });

  // Keep the latest draft while throttling output to the read-only screen.
  useEffect(() => {
    snapshot.current = { status, selected, turns, partial };
  }, [status, selected, turns, partial]);

  useEffect(() => {
    if (!sharing?.paired) return;
    let previous: typeof snapshot.current | undefined;
    function sync() {
      const next = snapshot.current;
      if (previous === next) return;
      previous = next;
      const recent = next.turns.slice(-12);
      const pinned = next.turns.find(t => t.id === next.selected);
      if (pinned && !recent.includes(pinned)) recent.unshift(pinned);
      publish({ ...next, turns: recent });
    }
    sync();
    const timer = window.setInterval(sync, 150);
    return () => window.clearInterval(timer);
  }, [sharing, publish]);

  return (
    <section className={s.panel} aria-label="独立展示">
      <div className={s.line}>
        <button type="button" disabled={relay.connection !== "ready"} onClick={() => relay.share(!sharing)}>
          <Monitor size={16} />{sharing ? "结束展示" : "开启独立展示"}
        </button>
        <span>{sharing?.paired ? "本机展示窗口已连接" : "仅用于本机第二个窗口或外接屏"}</span>
      </div>
      {sharing && !sharing.paired && <div className={s.details}>
        <output aria-label="六位配对码">{sharing.code}</output>
        <span>在只读窗口输入配对码，5 分钟内有效。</span>
        <button type="button" onClick={() => window.open(
          "http://127.0.0.1:8767/", "_blank", "popup,noopener,noreferrer,width=1080,height=720",
        )}>
          <ExternalLink size={15} />打开展示窗口
        </button>
      </div>}
    </section>
  );
}
