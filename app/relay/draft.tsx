import { LoaderCircle } from "lucide-react";
import type { Turn } from "./use-relay";
import s from "./room.module.css";

export function Draft({ turn }: { turn: Turn }) {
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
