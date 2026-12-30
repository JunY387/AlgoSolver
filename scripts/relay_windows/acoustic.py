"""Physical speaker-to-microphone test. The reference is for playback only."""

import asyncio
from contextlib import aclosing, suppress
import math

import numpy as np
from scipy.fft import irfft, next_fast_len, rfft, rfftfreq
import webrtcvad

import capture

MAX_FRAMES = int(25 / capture.PERIOD)


def rms(frame):
    return float(np.sqrt(np.mean(frame ** 2)))


def db(value):
    return round(20 * math.log10(max(1e-5, value)), 1)


def meter(value):
    # A linear scale hides quiet voices coming from an external loudspeaker.
    return min(1, max(0, (db(value) + 68) / 56))


def matches_playback(reference, heard):
    """Look for the delayed speaker signal before trusting speech in the room.

    Weighted cross-correlation flattens the frequency response of the speaker
    and mic. The original is used only as a timing reference, never as ASR input.
    """
    size = next_fast_len(len(reference) + len(heard))
    cross = rfft(heard, size) * rfft(reference, size).conj()
    freq = rfftfreq(size, 1 / 16000)
    cross[(freq < 200) | (freq > 5000)] = 0
    amplitude = np.abs(cross)
    if not amplitude.max():
        return False
    cross /= amplitude + .02 * amplitude.max()
    # The input was already open when output began. Allow for Windows buffer
    # latency and the propagation delay, but not arbitrary offsets in the room.
    correlation = irfft(cross, size)
    delay = int(np.argmax(np.abs(correlation[:min(16000, len(heard))])))
    if abs(correlation[delay]) <= 14 * rms(correlation):
        return False
    # A shared opening word can produce a peak. Check the energy contour of
    # the whole question in aligned 20 ms windows as well.
    size = min(len(reference), len(heard) - delay) // 320 * 320
    if size < .8 * len(reference):
        return False

    def contour(pcm):
        envelope = np.sqrt(np.mean(pcm.reshape(-1, 320) ** 2, axis=1))
        return envelope - envelope.mean()

    a, b = contour(reference[:size]), contour(heard[delay:delay + size])
    return a @ b > .25 * np.linalg.norm(a) * np.linalg.norm(b)


class Recording:
    """One short, RAM-only recording per controller, never accessible to viewers."""

    def __init__(self):
        self.finish = asyncio.Event()
        self.clear()

    def clear(self):
        self.samples = None
        self.microphone = None

    async def record(self, mic, send):
        self.clear()
        self.finish.clear()
        if not await asyncio.to_thread(capture.physical_mic, mic):
            raise RuntimeError("请选择可用的物理麦克风，不能使用系统回环。")
        chunks = []
        async with aclosing(capture.frames(mic)) as source:
            async for frame in source:
                if not chunks:
                    await send("recording")
                chunks.append(frame)
                if len(chunks) % 4 == 1:
                    await send("level", value=meter(rms(frame)))
                if self.finish.is_set() or len(chunks) >= MAX_FRAMES:
                    break
        if len(chunks) < 14:
            raise RuntimeError("录音太短，请录完一个完整问题。")
        samples = np.concatenate(chunks)
        if np.max(np.abs(samples)) < .001:
            raise RuntimeError("录音几乎无声，请检查麦克风是否静音，再靠近麦克风提问。")
        self.samples = samples
        self.microphone = mic
        await send("recorded", seconds=round(len(self.samples) / 16000, 1),
                   peak=db(np.max(np.abs(self.samples))))

    async def measure(self, output, send, backend):
        if self.samples is None or not await asyncio.to_thread(capture.physical_mic, self.microphone):
            raise RuntimeError("请用已连接的物理麦克风重新录制问题。")
        if not any(item["id"] == output for item in await asyncio.to_thread(capture.outputs)):
            raise RuntimeError("外放设备不可用，请刷新并选择扬声器。")
        await send("calibrating", backend=backend)
        # A new input stream is opened only after the original has been closed.
        # Get a baseline before starting output and retain a short acoustic tail.
        baseline, heard = [], []
        async with aclosing(capture.frames(self.microphone)) as source:
            for _ in range(30):
                baseline.append(rms(await anext(source)))
            await send("playing")
            # A quiet first take otherwise suffers attenuation twice. Adjust
            # the playback copy only, without touching Windows volume levels.
            gain = min(20, max(1, .5 / max(.001, float(np.max(np.abs(self.samples))))))
            playback = asyncio.create_task(capture.play(output, self.samples * gain))
            try:
                tail = 0
                while tail < 22:
                    frame = await anext(source)
                    heard.append(frame)
                    if len(heard) % 4 == 1:
                        await send("level", value=meter(rms(frame)))
                    if playback.done():
                        await playback  # Surface output failures before recognition.
                        tail += 1
                    if len(heard) > 960:
                        raise RuntimeError("外放超时，请检查扬声器。")
            finally:
                playback.cancel()
                with suppress(asyncio.CancelledError):
                    await playback

        audio = np.concatenate(heard)
        noise = float(np.median(baseline[5:]))
        peak = float(np.max(np.abs(audio)))
        signal = float(np.percentile([rms(frame) for frame in heard], 90))
        await send("measured", noise=db(noise), peak=db(peak), signal=db(signal))
        if signal < max(.0004, noise * 1.5):
            raise RuntimeError("没有听清外放。请确认扬声器能出声、麦克风未静音，或将两者靠近后重测。")
        if not matches_playback(self.samples, audio):
            raise RuntimeError("麦克风收到的声音与外放问题不匹配。请确认扬声器有声音，保持安静后重测。")
        # Gain is applied to the second recording only, after measuring its raw level.
        gain = min(30, .85 / max(peak, .001))
        audio *= gain
        vad = webrtcvad.Vad(2)
        if sum(vad.is_speech((f * 32767).astype("<i2").tobytes(), 16000)
               for f in audio.reshape(-1, capture.SAMPLES)) < 8:
            raise RuntimeError("麦克风收到了声音，但未检测到清晰语音。请换个位置重测。")
        return audio
