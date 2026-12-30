import { AutoScanGate, capturePhoto, makeFrameReader } from "../../camera";
import type { solverSession, Target } from "./session";

type Solver = ReturnType<typeof solverSession>;

// One lifetime per active camera connection. Never stop the track here —
// the paired device owns it and keeps its own preview in standby.
export function attachFeed(video: HTMLVideoElement, stream: MediaStream) {
  const gate = new AutoScanGate();
  const read = makeFrameReader();
  let attached = true;
  let busy = false;
  video.srcObject = stream;

  function readable() {
    return attached && video.srcObject === stream && !document.hidden && !video.paused &&
      video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA && video.videoWidth > 0 && video.videoHeight > 0 &&
      stream.getVideoTracks().some(track => track.readyState === "live" && track.enabled && !track.muted);
  }

  async function take(solver: Solver, target?: Target) {
    if (busy || (!target && !solver.canAuto)) return;
    if (!readable()) {
      gate.resetObservation();
      if (target) throw new Error("画面暂不可用，请让收录端保持前台显示。");
      return;
    }
    // The preview uses contain. Preserve every pixel of the remote frame,
    // even when the phone and the display have different orientations.
    const viewport = { width: video.videoWidth, height: video.videoHeight, fit: "contain" as const };
    const frame = read?.(video, 1, viewport) ?? null;
    if (!target && (!frame || !gate.shouldScan(frame, performance.now(), true))) return;
    busy = true;
    try {
      const editor = (target ?? solver.control?.target) === "editor";
      const photo = await capturePhoto(video, 1, viewport, editor);
      // Encoding can finish after the user has switched back to Relay.
      if (!readable()) return;
      const outcome = await solver.submit(photo, target);
      if (outcome && attached) gate.complete(frame, outcome, performance.now());
    } finally {
      busy = false;
    }
  }

  return {
    take,
    get busy() { return busy; },
    detach() {
      attached = false;
      video.pause();
      video.srcObject = null;
    },
  };
}
