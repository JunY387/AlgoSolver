import { editorEditLabel, editorEdits } from "./editor-template";
import type { AnswerEditor } from "./editor-template";
import GuidedCode from "./guided-code";

export default function EditorGuide({ editor, code }: { editor?: AnswerEditor; code: string }) {
  if (!editor) return null;
  const { mode, template, coverage } = editor;
  const complete = coverage === "complete" && !!template;
  const edits = complete ? editorEdits(template, code) : [];
  const modeLabel = mode === "acm" ? "ACM 模式" : mode === "function" ? "函数／类模板" : "";
  return (
    <section className="editor-guide" aria-label="编辑器修改说明">
      {modeLabel && <p className="editor-mode">{modeLabel}</p>}
      {complete ? (
        <div>
          {edits.length > 0 && <ol aria-label="逐行修改位置">{edits.map(edit =>
            <li key={edit.start}>{editorEditLabel(edit)}</li>
          )}</ol>}
          <details className="statement">
            <summary>查看原代码和逐行修改内容</summary>
            {edits.length > 0 ? <ol>{edits.map(edit => (
              <li key={edit.start}>
                <strong>{editorEditLabel(edit)}</strong>
                {edit.removed.length > 0 && <p className="preserve-lines editor-removed">{edit.removed.join("\n")}</p>}
                {edit.added.length > 0 && <pre className="editor-added"><GuidedCode text={edit.added.join("\n")} /></pre>}
              </li>
            ))}</ol> : <p>识别到的编辑器代码已与答案一致。</p>}
            <details className="statement"><summary>查看识别到的原代码</summary><pre><GuidedCode text={template} /></pre></details>
          </details>
        </div>
      ) : coverage === "complete" ? <p className="editor-mode">编辑器为空，从第 1 行粘贴完整代码。</p> : (
        <p className="editor-mode">{coverage === "partial" ? "右侧代码未完整入镜，补拍后可生成逐行修改说明。"
          : "右侧编辑器未入镜，同时拍到题目标题和编辑器即可生成逐行修改说明。"}</p>
      )}
    </section>
  );
}
