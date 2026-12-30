"use client";

import { maxReadFrames } from "./document-capture";
import type { CaptureClick, CaptureControl } from "./display-snapshot";

type Props = {
  control: CaptureControl;
  choice: boolean;
  editorHasRows: boolean;
  failed: boolean;
  disabled: boolean;
  scanner?: boolean;
  onClick: (action: CaptureClick) => void;
};

export default function CaptureControls({ control, choice, editorHasRows, failed, disabled, scanner, onClick }: Props) {
  const full = control.readingCode && (control.frameCount ?? 0) >= maxReadFrames;
  const inactive = disabled || !!control.busy || !control.scanId;
  const secondary = scanner ? "scanner-button scanner-neutral scanner-manual" : "button secondary compact";
  const primary = scanner ? "scanner-button scanner-primary scanner-manual" : "button primary compact";
  return <>
    {!control.readingCode && <button type="button" className={secondary} onClick={() => onClick("scan_statement")} disabled={inactive}
      title="第一次点击建立本题，再点只补拍本题">扫本题</button>}
    {!control.imagesOnly && <button type="button" className={secondary} onClick={() => onClick("scan_editor")} disabled={inactive || choice || full}
      title={full ? "请先解析或撤销一屏" : control.readingCode ? "将当前画面加入本题，支持无行号代码和相关说明" : "补拍编辑器，行号和整行代码必须同时可见"}>
      {full ? `已满 ${maxReadFrames} 屏` : control.readingCode ? editorHasRows ? "加录代码" : "扫代码" : "扫编辑器"}
    </button>}
    <button type="button" className={secondary} onClick={() => onClick("undo_frame")} disabled={inactive || !control.canUndo}
      title="恢复到上次追加前，并暂停自动续扫">撤销上一屏</button>
    {!control.imagesOnly && <button type="button" className={secondary} aria-pressed={control.autoContinue}
      title="只续扫本题，跟随上一次手动选择的区域" onClick={() => onClick("toggle_auto")} disabled={inactive || full}>
      {control.autoContinue ? "自动续扫 · 开" : "自动续扫 · 关"}
    </button>}
    <button type="button" className={primary + " capture-solve"} onClick={() => onClick("solve_current")}
      disabled={inactive || !control.canAdvance || !!control.editorGap}
      title={control.editorGap || (control.canReturn ? "尚未加录新内容，返回已生成的解析" : control.readingCode ? "结合全部收录画面联想拼接，标出 AI 推测的部分" : editorHasRows ? "我已核对最后一行，使用本题和已拍到的编辑器解题" : "按已收录内容解题")}>
      {control.canReturn ? "返回解析" : control.readingCode ? failed ? "重新解析" : "开始解析" : failed ? "重新解题" : editorHasRows ? "确认到底并解题" : "开始解题"}
    </button>
    {!choice && !control.readingCode && control.canForceSolve !== undefined && (
      <button type="button" className={secondary} disabled={inactive || !control.canForceSolve}
        title="立即使用已收录内容解题，自动补全缺行、修正可疑逻辑，保留实拍原文"
        onClick={() => onClick("force_solve")}>强制解题</button>
    )}
  </>;
}
