"use client";

import { ArrowLeft, ArrowRight, Lightbulb, RotateCcw } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import styles from "./relay.module.css";

// Prompts and WAVs from UTSGJohnsonSong/relay-mac-beta 0.6.7, Resources/Practice.html.
const scenes = [
  {
    name: "系统设计",
    lines: [
      ["Practice", "How would you design a rate limiter?", "先说清楚要限制谁的请求，再介绍你会用什么算法。"],
      ["Limit", "Assume each user can send at most one hundred requests per minute.", "沿用刚才的设计，说明怎样为每个用户每分钟限流 100 次。"],
      ["Race", "What happens if two requests arrive at exactly the same time?", "假设只剩一次请求额度，解释怎样避免两个请求同时通过。"],
    ],
  },
  {
    name: "代码追问",
    lines: [
      ["Function", "Write a Python function that returns the first repeated number in a list.", "用 [4, 2, 4] 举例，解释遍历到哪个位置时会返回 4。"],
      ["Change", "Change the function so it returns the index of the second occurrence instead.", "同一个输入现在应返回下标 2。说说你会改动哪一行。"],
      ["Complexity", "What is the time and space complexity?", "分别说明列表长度如何影响遍历次数和额外存储空间。"],
    ],
  },
  {
    name: "个人经历",
    lines: [
      ["Introduction", "Can you give me a brief introduction?", "用两三句话介绍自己，挑一段和目标岗位最相关的经历。"],
      ["Team", "Tell me about a time you disagreed with a teammate.", "回想一次真实的分歧，说明双方的顾虑、你的做法和最后的结果。"],
      ["Lesson", "What did you learn from that?", "结合刚才的例子，说说下一次遇到类似情况会怎么做。"],
    ],
  },
  {
    name: "小组讨论",
    lines: [
      ["Discuss", "The demo is on Friday, and the search results are still inconsistent. I think we should cut the scope.", "先回应对方对演示效果的担忧，再提出一个周五前能完成的方案。"],
      ["Invite", "I would love to hear your thoughts on this.", "明确说出你建议保留哪些功能，以及为什么。最后邀请对方补充意见。"],
    ],
  },
] as const;

export default function Practice({ paused = false }: { paused?: boolean }) {
  const player = useRef<HTMLAudioElement>(null);
  useEffect(() => {
    if (paused) player.current?.pause();
  }, [paused]);
  const [scene, setScene] = useState(0);
  const [index, setIndex] = useState(0);
  const { name, lines } = scenes[scene];
  const [file, question, hint] = lines[index];
  const audio = file === "Practice" ? "/relay/Practice.wav" : `/relay/PracticeClips/${file}.wav`;
  const isLast = index === lines.length - 1;

  return (
    <>
      <nav className={styles.scenes} aria-label="练习场景">
        {scenes.map(({ name }, i) => (
          <button key={name} type="button" aria-pressed={i === scene} onClick={() => {
            setScene(i);
            setIndex(0);
          }}>
            {name}
          </button>
        ))}
      </nav>
      <article className={styles.card}>
        <div className={styles.progress}>
          <span>{name}　{index + 1} / {lines.length}</span>
          <div aria-hidden="true">
            {lines.map(([id], i) => <span key={id} className={i <= index ? styles.filled : undefined} />)}
          </div>
        </div>
        <h2 lang="en" aria-live="polite">{question}</h2>
        <audio ref={player} src={audio} controls preload="metadata" aria-label="播放本句英文语音" />
        <p className={styles.hint}><Lightbulb size={19} aria-hidden="true" />{hint}</p>
        <footer className={styles.actions}>
          <button type="button" disabled={index === 0} onClick={() => setIndex(index - 1)}>
            <ArrowLeft size={17} aria-hidden="true" />上一句
          </button>
          <button type="button" className={styles.next} onClick={() => setIndex(isLast ? 0 : index + 1)}>
            {isLast
              ? <>重新练习<RotateCcw size={17} aria-hidden="true" /></>
              : <>下一句<ArrowRight size={17} aria-hidden="true" /></>}
          </button>
        </footer>
      </article>
    </>
  );
}
