import type { Metadata } from "next";
import { AudioLines } from "lucide-react";
import BackToHome from "../back-to-home";
import RelayRoom from "./room";
import styles from "./relay.module.css";

export const metadata: Metadata = {
  title: "Relay · 模拟面试",
  description: "本机实时转写、模拟面试参考回答和英文语音练习。",
};

export default function RelayPage() {
  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <div className={styles.bar}>
          <div className={styles.brand}>
            <span><AudioLines size={25} aria-hidden="true" /></span>
            Relay
          </div>
          <BackToHome className={styles.back} />
        </div>
      </header>
      <RelayRoom />
    </div>
  );
}
