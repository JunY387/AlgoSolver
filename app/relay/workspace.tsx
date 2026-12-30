"use client";

import { useEffect, useState } from "react";
import { ArrowLeft, AudioLines, BookUser, LockKeyhole } from "lucide-react";
import BackToHome from "../back-to-home";
import RelayRoom from "./room";
import AcousticTest from "./test/acoustic-test";
import { useRelay } from "./use-relay";
import BackgroundDialog from "./background/dialog";
import type { Vault } from "./background/vault";
import s from "./relay.module.css";

export default function Workspace({ testing = false }: { testing?: boolean }) {
  const [active, setActive] = useState<Vault | null>(null);
  const [dialog, setDialog] = useState<"entry" | "library" | false>("entry");
  const relay = useRelay(active?.data.profile);
  const busy = relay.phase !== "idle";

  useEffect(() => {
    function leave() {
      setActive(null);
      setDialog(false);
    }
    function restore(e: PageTransitionEvent) {
      if (e.persisted) setDialog("entry");
    }
    window.addEventListener("pagehide", leave);
    window.addEventListener("pageshow", restore);
    return () => {
      window.removeEventListener("pagehide", leave);
      window.removeEventListener("pageshow", restore);
    };
  }, []);

  function change(vault: Vault | null) {
    if (active && !vault) relay.forget();
    setActive(vault);
    setDialog(false);
  }

  return (
    <div className={s.page}>
      <header className={s.header}>
        <div className={s.bar}>
          <div className={s.brand}><span><AudioLines size={25} aria-hidden="true" /></span>Relay</div>
          <div className={s.library}>
            <button type="button" disabled={busy} data-enabled={!!active}
              title={busy ? "停止收音后可以编辑背景库" : "管理个人背景库"} onClick={() => setDialog("library")}>
              <BookUser size={17} />背景库{active && "已启用"}
            </button>
            {active && <button type="button" title="锁定背景库、结束收音并清空本轮记录" onClick={() => change(null)}>
              <LockKeyhole size={15} />锁定
            </button>}
            {testing ? <a className={s.back} href="/relay"><ArrowLeft size={16} />返回 Relay</a>
              : <BackToHome className={s.back} />}
          </div>
        </div>
      </header>
      {testing ? <AcousticTest relay={relay} /> : <RelayRoom relay={relay} />}
      {dialog && <BackgroundDialog current={active} showCapture={!testing && dialog === "entry"}
        onChange={change} onCancel={() => setDialog(false)} />}
    </div>
  );
}
