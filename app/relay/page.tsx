import type { Metadata } from "next";
import Link from "next/link";
import { ArrowLeft, AudioLines } from "lucide-react";
import Practice from "./practice";
import styles from "./relay.module.css";

export const metadata: Metadata = {
  title: "Relay · 英语模拟面试",
  description: "听英文提问，练习系统设计、代码追问、个人经历和小组讨论。",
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
          <Link href="/" className={styles.back}>
            <ArrowLeft size={17} aria-hidden="true" />返回首页
          </Link>
        </div>
      </header>
      <main className={styles.main}>
        <h1>英语模拟面试</h1>
        <p>选择一个场景，听完英文提问后试着用英语回答，再听下一句。</p>
        <Practice />
        <p className={styles.note}>仅供模拟练习。播放预录语音时不会打开麦克风或录制回答。</p>
      </main>
    </div>
  );
}
