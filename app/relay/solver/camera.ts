// The stock scanner opens a video-only stream and stops its tracks on exit.
// Adapt only the embedded document's MediaDevices instance. The parent and
// standalone /algo-solver retain their original browser implementations.
export function bindCamera(devices: MediaDevices) {
  const original = Object.getOwnPropertyDescriptor(devices, "getUserMedia");
  let source: MediaStreamTrack | undefined;
  let borrowed: MediaStreamTrack | undefined;
  let pending: { resolve: (stream: MediaStream) => void; reject: (error: Error) => void } | undefined;

  function release() {
    const track = borrowed;
    borrowed = undefined;
    if (track?.readyState !== "live") return;
    track.stop();
    // stop() alone does not notify the scanner to clear its last visible frame.
    track.dispatchEvent(new Event("ended"));
  }

  function deliver() {
    if (!pending || !source?.enabled || source.muted || source.readyState !== "live") return;
    borrowed = source.clone();
    pending.resolve(new MediaStream([borrowed]));
    pending = undefined;
  }

  function setStream(stream: MediaStream | null) {
    const next = stream?.getVideoTracks()[0];
    if (next === source) return;
    source?.removeEventListener("unmute", deliver);
    source?.removeEventListener("ended", release);
    source?.removeEventListener("mute", release);
    release();
    source = next;
    source?.addEventListener("unmute", deliver);
    source?.addEventListener("ended", release);
    source?.addEventListener("mute", release);
    deliver();
  }

  function cancel() {
    pending?.reject(new DOMException("已结束相机请求。", "AbortError"));
    pending = undefined;
  }

  function open(constraints?: MediaStreamConstraints) {
    if (!constraints?.video || constraints.audio) {
      return Promise.reject(new DOMException("收录端只提供题目视频。", "NotAllowedError"));
    }
    cancel();
    release();
    // The user may enter the scanner before the capture device finishes connecting.
    return new Promise<MediaStream>((resolve, reject) => {
      pending = { resolve, reject };
      deliver();
    });
  }

  Object.defineProperty(devices, "getUserMedia", { configurable: true, value: open });
  return {
    setStream,
    dispose() {
      cancel();
      setStream(null);
      if (original) Object.defineProperty(devices, "getUserMedia", original);
      else Reflect.deleteProperty(devices, "getUserMedia");
    },
  };
}
