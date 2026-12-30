import Link from "next/link";
import { ArrowRight } from "lucide-react";
import styles from "./home.module.css";

const tools = [
  {
    name: "Algo Solver",
    href: "/algo-solver",
    description: "拍照识别题目，查看解题思路和代码。",
    theme: styles.solver,
  },
  {
    name: "Relay",
    href: "/relay",
    description: "听英文面试题，练习回答和应对追问。",
    theme: styles.relay,
  },
];

export default function Home() {
  return (
    <main className={styles.home}>
      <div className={styles.content}>
        <header className={styles.heading}>
          <div className={styles.brand}>
            <svg width="28" height="28" viewBox="0 0 28 28" fill="none" aria-hidden="true">
              <path d="M2 10 14 3l12 7-12 7Z" fill="#14745e" />
              <path d="m2 17 5-3 7 4 7-4 5 3-12 7Z" fill="#5492ce" />
            </svg>
            面试练习
          </div>
          <h1>今天想练什么？</h1>
        </header>
        <nav className={styles.tools} aria-label="选择练习">
          {tools.map(tool => (
            <Link key={tool.href} href={tool.href} className={`${styles.tool} ${tool.theme}`}>
              <div className={styles.art} aria-hidden="true" />
              <div className={styles.copy}>
                <div>
                  <h2>{tool.name}</h2>
                  <p>{tool.description}</p>
                </div>
                <span className={styles.arrow}><ArrowRight size={21} aria-hidden="true" /></span>
              </div>
            </Link>
          ))}
        </nav>
      </div>
    </main>
  );
}
