import type { Answer } from "./scan-session";
import { formatSpokenCode } from "./spoken-code";

type Question = { number: string; title: string };
export type SpokenCodeLine = { entryId: string; number: number };
type Phrase = { text: string; line: SpokenCodeLine | null; audio?: Blob };
type Synthesize = (text: string, signal: AbortSignal) => Promise<Blob>;

const phraseLength = 100;
type Clip = { url: string; priming: boolean };

function silentStartupClip() {
  const rate = 16000;
  const samples = 2880;
  const buffer = new ArrayBuffer(44 + samples * 2);
  const view = new DataView(buffer);
  const ascii = (offset: number, text: string) => {
    for (let index = 0; index < text.length; index++) view.setUint8(offset + index, text.charCodeAt(index));
  };
  ascii(0, "RIFF"); view.setUint32(4, buffer.byteLength - 8, true);
  ascii(8, "WAVEfmt "); view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); view.setUint16(22, 1, true);
  view.setUint32(24, rate, true); view.setUint32(28, rate * 2, true);
  view.setUint16(32, 2, true); view.setUint16(34, 16, true);
  ascii(36, "data"); view.setUint32(40, samples * 2, true);
  return new Blob([buffer], { type: "audio/wav" });
}

function questionLabel({ number, title }: Question): string {
  if (number) return `第 ${number} 题`;
  return title || "题号未识别";
}

function speechPhrases(text: string, line: SpokenCodeLine | null = null): Phrase[] {
  const phrases: Phrase[] = [];
  let rest = text;
  while (rest.length > phraseLength) {
    const slice = rest.slice(0, phraseLength);
    const boundary = Math.max(...["，", "；", "。", "、", ", ", "; ", ". "].map(punctuation => slice.lastIndexOf(punctuation)));
    const space = slice.lastIndexOf(" ");
    const end = boundary >= phraseLength / 2 ? boundary + 1 : space >= phraseLength / 2 ? space : phraseLength;
    phrases.push({ text: rest.slice(0, end), line });
    rest = rest.slice(end).trimStart();
  }
  if (rest) phrases.push({ text: rest, line });
  return phrases;
}

function codePhrases(code: string, entryId?: string, startLine = 1): Phrase[] {
  return formatSpokenCode(code).slice(startLine - 1).flatMap((text, index) => {
    const line = entryId === undefined ? null : { entryId, number: startLine + index };
    const phrases = speechPhrases(text, line);
    return [...phrases, ...phrases, ...phrases];
  });
}

function spokenOptions(answer: Answer): string {
  const options = (answer.selectedOptions ?? []).map(label => {
    const text = answer.options?.find(option => option.label === label)?.text
      ?? answer.spokenOptions?.find(option => option.label === label)?.text;
    return `选项 ${label}${text ? `，${text}` : ""}`;
  });
  return options.length ? `正确答案是${options.join("；")}。` : "";
}

export function supportsScanVoice() {
  if (typeof window === "undefined" || typeof window.Audio !== "function" || typeof URL.createObjectURL !== "function") return false;
  const { userAgent, maxTouchPoints } = window.navigator;
  if (/Android|iPhone|iPod|iPad|Windows Phone/i.test(userAgent)) return false;
  // iPad and phones can request a desktop user agent.
  if (maxTouchPoints > 0 && (/Macintosh/.test(userAgent) ||
      window.matchMedia?.("(hover: none) and (pointer: coarse)").matches)) return false;
  return true;
}

export async function synthesizeMandarin(text: string, key: string, signal: AbortSignal): Promise<Blob> {
  if (!key) throw new Error("请先设置 OpenAI API 密钥，再播放中文语音。");
  let response: Response;
  try {
    response = await fetch("/api/voice", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-OpenAI-Key": key },
      body: JSON.stringify({ text }),
      signal,
    });
  } catch (error) {
    if (signal.aborted) throw error;
    throw new Error("无法连接中文语音服务，请稍后重试。");
  }
  if (!response.ok) {
    const body: unknown = await response.json().catch(() => null);
    const message = body && typeof body === "object" && "error" in body && typeof body.error === "string"
      ? body.error : "中文语音生成失败，请重试。";
    throw new Error(message);
  }
  const audio = await response.blob();
  if (!audio.size || !audio.type.startsWith("audio/")) throw new Error("语音服务未返回可播放的音频。");
  return audio;
}

export class ScanVoice {
  private enabled = true;
  private manualPlayback = false;
  private armed = false;
  private busy = false;
  private phrases: Phrase[] = [];
  private activeLine: SpokenCodeLine | null = null;
  private audio: HTMLAudioElement | null = null;
  private clip: Clip | null = null;
  private synthesis: AbortController | null = null;
  private blocked = false;
  private attempt = 0;
  private timeout: number | undefined;

  constructor(private readonly onMessage: (message: string) => void,
    private readonly onBusy: (busy: boolean) => void,
    private readonly onCodeLine: (line: SpokenCodeLine | null) => void,
    private readonly synthesize: Synthesize) {}

  isBusy() {
    return this.busy;
  }

  prime() {
    if ((!this.enabled && !this.manualPlayback) || !supportsScanVoice()) return;
    if (this.blocked && this.clip) {
      this.playClip();
    } else if (!this.armed && !this.clip && !this.synthesis) {
      // Unlock the same unmuted player on the tap without playing an audible tone.
      this.loadClip(silentStartupClip(), true);
    }
  }

  setEnabled(enabled: boolean) {
    if (!enabled && this.isBusy()) return;
    this.enabled = enabled;
    if (!enabled) this.stop();
  }

  test() {
    if ((!this.enabled && !this.manualPlayback) || !supportsScanVoice()) return;
    if (this.blocked && this.clip) {
      this.playClip();
      return;
    }
    if (this.isBusy()) return;
    this.phrases.push(...speechPhrases("中文播报已就绪。语音由人工智能生成。"),
      ...speechPhrases(formatSpokenCode("return count + 1")[0]));
    this.prime();
    this.playNext();
  }

  replay(question: Question, answer: Answer, entryId?: string) {
    if (!this.isBusy()) this.prime();
    this.solved(question, answer, true, entryId);
  }

  readCodeLine(entryId: string, code: string, line: number) {
    if (!Number.isInteger(line) || line < 1 || !supportsScanVoice()) return;
    const phrases = codePhrases(code, entryId, line);
    if (!phrases.length) return;

    // Replace the current reading without releasing the scan lock between clips.
    this.manualPlayback = true;
    this.phrases = phrases;
    this.synthesis?.abort();
    this.synthesis = null;
    this.releaseClip();
    this.onMessage("");
    this.setActiveLine(phrases[0].line);
    this.prime();
    this.playNext();
  }

  recognized(question: Question) {
    if (!this.enabled || !supportsScanVoice()) return;
    this.phrases.push(...speechPhrases(`扫描成功。${questionLabel(question)}，正在解题。`));
    this.playNext();
  }

  solved(question: Question, answer: Answer, cached = false, entryId?: string) {
    if (!this.enabled || !supportsScanVoice()) return;
    const label = questionLabel(question);
    const first = cached ? `正在播报已保存的答案。${label}。` : `解题成功。${label}。`;
    const answerPhrases = answer.kind === "single_choice" || answer.kind === "multiple_choice"
      ? speechPhrases(spokenOptions(answer))
      : codePhrases(answer.code, entryId);
    this.phrases.push(...speechPhrases(first), ...answerPhrases);
    this.playNext();
  }

  stop() {
    this.manualPlayback = false;
    this.phrases = [];
    this.synthesis?.abort();
    this.synthesis = null;
    this.releaseClip();
    this.setActiveLine(null);
    this.updateBusy();
    this.onMessage("");
  }

  private playNext() {
    this.updateBusy();
    if (this.clip || this.synthesis || (!this.enabled && !this.manualPlayback)) return;
    const phrase = this.phrases.shift();
    if (phrase) {
      this.setActiveLine(phrase.line);
      void this.prepare(phrase);
    } else {
      this.manualPlayback = false;
      this.setActiveLine(null);
    }
  }

  private setActiveLine(line: SpokenCodeLine | null) {
    if (this.activeLine?.entryId === line?.entryId && this.activeLine?.number === line?.number) return;
    this.activeLine = line;
    this.onCodeLine(line);
  }

  private updateBusy() {
    const busy = this.phrases.length > 0 || !!this.synthesis || (!!this.clip && !this.clip.priming);
    if (busy === this.busy) return;
    this.busy = busy;
    this.onBusy(busy);
  }

  private async prepare(phrase: Phrase) {
    const controller = new AbortController();
    this.synthesis = controller;
    try {
      const audio = phrase.audio ??= await this.synthesize(phrase.text, controller.signal);
      if (this.synthesis !== controller) return;
      this.loadClip(audio, false);
      this.synthesis = null;
    } catch (error) {
      if (this.synthesis !== controller) return;
      this.stop();
      this.onMessage(error instanceof Error ? error.message : "中文语音生成失败，请重试。");
    }
  }

  private loadClip(blob: Blob, priming: boolean) {
    const audio = this.audio ??= new window.Audio();
    const url = URL.createObjectURL(blob);
    this.clip = { url, priming };
    audio.src = url;
    this.playClip();
  }

  private playClip() {
    const { audio, clip } = this;
    if (!audio || !clip) return;
    const attempt = ++this.attempt;
    const current = () => this.clip === clip && attempt === this.attempt;
    const hold = () => {
      if (!current()) return;
      window.clearTimeout(this.timeout);
      this.attempt++;
      this.armed = false;
      if (clip.priming) {
        this.releaseClip();
        this.playNext();
      } else {
        this.blocked = true;
        audio.pause();
        this.onMessage("语音未能播放，点试播可继续。");
      }
    };

    this.blocked = false;
    audio.onended = () => {
      if (!current()) return;
      this.releaseClip();
      this.playNext();
    };
    audio.onerror = hold;
    window.clearTimeout(this.timeout);
    this.timeout = window.setTimeout(hold, 3500);
    try {
      void audio.play().then(() => {
        if (!current()) return;
        window.clearTimeout(this.timeout);
        const duration = Number.isFinite(audio.duration) ? audio.duration : 0;
        this.timeout = window.setTimeout(hold, Math.max(12000, duration * 1000 + 6000));
        this.armed = true;
        if (!clip.priming) this.onMessage("");
      }, hold);
    } catch {
      hold();
    }
  }

  private releaseClip() {
    if (!this.clip || !this.audio) return;
    window.clearTimeout(this.timeout);
    const clip = this.clip;
    this.clip = null;
    this.blocked = false;
    this.audio.onended = null;
    this.audio.onerror = null;
    this.audio.pause();
    URL.revokeObjectURL(clip.url);
  }
}
