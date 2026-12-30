import type { FrameOutcome } from "../../camera";
import type { CaptureControl, ManualCaptureRequest } from "../../display-snapshot";
import type { useScanSession } from "../../scan-session";

type Session = ReturnType<typeof useScanSession>;
type FrameRequest<T> = (photo: Blob, manual: T, questionId: string | null) => Promise<FrameOutcome | null>;
type Control = CaptureControl & { autoContinue?: boolean; canUndo?: boolean; editorGap?: string };

// Both versions of the scanner share the same recognition and history pipeline.
// Older scanners advance from statement to editor before solving.
type Scanner = Omit<Session, "scanFrame" | "click" | "finishCurrentCollection" | "skipEditor"> & (
  | { click(action: "toggle_auto" | "undo_frame" | "solve_current"): void;
      scanFrame: FrameRequest<ManualCaptureRequest | undefined> }
  | { finishCurrentCollection(): void; skipEditor(): void; scanFrame: FrameRequest<boolean> }
);

export type Target = Control["target"];

export function solverSession(scan: Scanner) {
  const { currentId, entries } = scan.snapshot;
  const control: Control | undefined = scan.snapshot.captureControl;
  const current = entries.find(entry => entry.id === currentId);
  const collecting = current?.phase === "collecting";
  const modern = "click" in scan;
  const editor = control?.target === "editor";
  const canAuto = collecting && !!control && control.autoContinue !== false;

  async function submit(photo: Blob, target?: Target) {
    if (!control?.scanId || scan.isBusy() || (!target && !canAuto)) return null;
    const request: ManualCaptureRequest | undefined = target && {
      id: control.id, scanId: control.scanId, action: target === "editor" ? "scan_editor" : "scan_statement",
    };
    if (request) scan.handleCaptureRequest(request);
    try {
      return await (modern
        ? scan.scanFrame(photo, request, currentId)
        : scan.scanFrame(photo, !!request, currentId));
    } finally {
      if (request) scan.finishManualScan(request.scanId);
    }
  }

  function solve() {
    if (!current) return;
    if (current.phase === "failed") scan.retry(current.id);
    else if (modern) scan.click("solve_current");
    else {
      if (!editor && current.problem.kind === "algorithm") scan.finishCurrentCollection();
      if (current.problem.kind === "algorithm" && !current.editorCollection?.frames) scan.skipEditor();
      else scan.finishCurrentCollection();
    }
  }

  return {
    current, control, submit, solve, canAuto,
    canStatement: modern || !editor,
    canEditor: (!current || current.problem.kind === "algorithm") && (modern || editor),
    beginEditor: !modern && !editor && collecting && current.problem.kind === "algorithm"
      ? () => scan.finishCurrentCollection() : undefined,
    undo: modern && control?.canUndo ? () => scan.click("undo_frame") : undefined,
    enableAuto() {
      if (modern && control?.autoContinue === false) scan.click("toggle_auto");
    },
  };
}
