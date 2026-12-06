import { synthesize, toWav } from "./picovox-2.0.5/lib/index.js";

const voice = { voice: "kate", rate: 0.96 };

self.addEventListener("message", async ({ data }) => {
  const { id, text } = data ?? {};
  if (!Number.isSafeInteger(id)) return;

  try {
    if (typeof text !== "string") {
      // PicoVox loads its model weights on the first synthesis.
      await synthesize("Voice ready.", voice);
      self.postMessage({ id, ok: true });
      return;
    }

    const { samples, sampleRate } = await synthesize(text, voice);
    if (!samples.length) throw new Error("Speech output is empty");
    const wav = toWav(samples, sampleRate);
    self.postMessage({ id, ok: true, wav: wav.buffer }, [wav.buffer]);
  } catch {
    self.postMessage({ id, ok: false });
  }
});
