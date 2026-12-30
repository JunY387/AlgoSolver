import type { Metadata } from "next";
import { ArrowLeft, AudioLines } from "lucide-react";
import styles from "../relay.module.css";
import AcousticTest from "./acoustic-test";

export const metadata: Metadata = {
  title: "麦克风灵敏度测试 · Relay",
  description: "录制一个问题，通过电脑扬声器外放，再用同一支麦克风收音并检查转写和回答。",
};

export default function TestPage() {
  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <div className={styles.bar}>
          <div className={styles.brand}>
            <span><AudioLines size={25} aria-hidden="true" /></span>Relay
          </div>
          {/* Native navigation closes the recording session on pagehide. */}
          <a className={styles.back} href="/relay"><ArrowLeft size={16} />返回 Relay</a>
        </div>
      </header>
      <AcousticTest />
    </div>
  );
}
