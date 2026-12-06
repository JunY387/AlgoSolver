type Pending = {
  resolve: (wav: ArrayBuffer | undefined) => void;
  reject: (error: Error) => void;
  timer: number;
};

let worker: Worker | null = null;
let sequence = 0;
let preparation: Promise<void> | null = null;
const pending = new Map<number, Pending>();

export function supportsLocalSpeech() {
  return typeof window !== "undefined" && typeof window.Worker === "function"
    && typeof window.DecompressionStream === "function";
}

function resetWorker(instance: Worker) {
  if (worker !== instance) return;
  worker = null;
  preparation = null;
  instance.terminate();
  for (const request of pending.values()) {
    window.clearTimeout(request.timer);
    request.reject(new Error("离线语音没有响应，请重新试播。"));
  }
  pending.clear();
}

function getWorker() {
  if (worker) return worker;
  const instance = new Worker("/voice/speech-worker.js?v=2.0.5", { type: "module" });
  worker = instance;

  instance.addEventListener("message", event => {
    const { id, ok, wav } = event.data ?? {};
    const request = pending.get(id);
    if (worker !== instance || !request) return;
    pending.delete(id);
    window.clearTimeout(request.timer);
    if (ok === true) request.resolve(wav);
    else request.reject(new Error("离线语音无法生成，请重新试播。"));
  });

  instance.addEventListener("error", () => resetWorker(instance));
  instance.addEventListener("messageerror", () => resetWorker(instance));
  return instance;
}

async function requestSpeech(text?: string) {
  if (!supportsLocalSpeech()) throw new Error("当前浏览器无法加载离线语音。");
  const instance = getWorker();
  return new Promise<ArrayBuffer | undefined>((resolve, reject) => {
    const id = ++sequence;
    const timer = window.setTimeout(() => resetWorker(instance), 35_000);
    pending.set(id, { resolve, reject, timer });
    try {
      instance.postMessage({ id, text });
    } catch {
      resetWorker(instance);
    }
  });
}

export function prepareLocalSpeech(): Promise<void> {
  preparation ??= requestSpeech().then(() => {}, error => {
    preparation = null;
    throw error;
  });
  return preparation;
}

export async function synthesizeLocalSpeech(text: string): Promise<Blob> {
  const wav = await requestSpeech(text);
  if (!(wav instanceof ArrayBuffer) || !wav.byteLength) {
    throw new Error("离线语音没有生成声音。");
  }
  return new Blob([wav], { type: "audio/wav" });
}
