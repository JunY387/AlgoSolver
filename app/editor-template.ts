export const editorModes = ["acm", "function", "unknown"] as const;
export const editorCoverages = ["complete", "partial", "not_visible"] as const;
export type EditorMode = (typeof editorModes)[number];
export type EditorCoverage = (typeof editorCoverages)[number];
export type EditorInfo = { mode: EditorMode; coverage: EditorCoverage };
export type AnswerEditor = EditorInfo & { template: string };

export function readEditor(mode: unknown, coverage: unknown): EditorInfo | undefined {
  const observedMode = editorModes.find(value => value === mode);
  const observedCoverage = editorCoverages.find(value => value === coverage);
  return observedMode && observedCoverage ? { mode: observedMode, coverage: observedCoverage } : undefined;
}

type EditorEdit = { start: number; removed: string[]; added: string[] };

export function editorEdits(template: string, answer: string): EditorEdit[] {
  const lines = (code: string) => code.replace(/\r\n/g, "\n").replace(/\n+$/, "").split("\n");
  const before = lines(template);
  const after = lines(answer);
  const edits: EditorEdit[] = [];
  let row = 0;
  let column = 0;
  if (before.length * after.length > 500_000) {
    while (row < before.length && row < after.length && before[row] === after[row]) row++;
    let oldEnd = before.length;
    let newEnd = after.length;
    while (oldEnd > row && newEnd > row && before[oldEnd - 1] === after[newEnd - 1]) {
      oldEnd--;
      newEnd--;
    }
    return oldEnd === row && newEnd === row ? [] : [
      { start: row + 1, removed: before.slice(row, oldEnd), added: after.slice(row, newEnd) },
    ];
  }

  const common = Array.from({ length: before.length + 1 }, () => new Uint32Array(after.length + 1));
  for (let oldLine = before.length - 1; oldLine >= 0; oldLine--) {
    for (let newLine = after.length - 1; newLine >= 0; newLine--) {
      common[oldLine][newLine] = before[oldLine] === after[newLine] ? 1 + common[oldLine + 1][newLine + 1]
        : Math.max(common[oldLine + 1][newLine], common[oldLine][newLine + 1]);
    }
  }

  let pending: EditorEdit | undefined;
  while (row < before.length || column < after.length) {
    if (row < before.length && column < after.length && before[row] === after[column]) {
      pending = undefined;
      row++;
      column++;
      continue;
    }
    if (!pending) {
      pending = { start: row + 1, removed: [], added: [] };
      edits.push(pending);
    }
    if (column === after.length || (row < before.length && common[row + 1][column] >= common[row][column + 1])) {
      pending.removed.push(before[row++]);
    } else {
      pending.added.push(after[column++]);
    }
  }
  return edits;
}

export function editorEditLabel({ start, removed, added }: EditorEdit) {
  if (!removed.length) return `在原第 ${start - 1 || 1} 行${start === 1 ? "前" : "后"}新增 ${added.length} 行`;
  const location = removed.length === 1 ? `原第 ${start} 行` : `原第 ${start}–${start + removed.length - 1} 行`;
  const placeholder = removed.every(line => /^\s*(?:pass|\.\.\.|raise\s+NotImplementedError(?:\(\))?|#\s*(?:TODO|FIXME|待实现|请实现|补全代码).*)?\s*$/iu.test(line));
  if (placeholder && added.length) return `在${location}的占位处补入 ${added.length} 行`;
  return added.length ? `${location}与答案有差异，请对照原模板核对 ${added.length} 行代码` : `答案未包含${location}，请保留原模板并核对`;
}

export function editorLabels(editor: AnswerEditor | undefined, code: string) {
  if (editor?.coverage !== "complete" || !editor.template) return [];
  return editorEdits(editor.template, code).map(editorEditLabel);
}
