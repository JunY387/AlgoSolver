"""WASAPI audio capture and independent speaker playback for the acoustic test."""

import asyncio
import re
import threading
from collections.abc import AsyncIterator
from contextlib import suppress

import numpy as np
import pyaudiowpatch as pa
from scipy.signal import resample_poly

SAMPLES = 480
PERIOD = SAMPLES / 16_000

# WASAPI marks render loopbacks, but software mixers can register as ordinary
# capture endpoints. Reject known routing products and Windows mixer names too.
_ROUTED = re.compile(
    r"loop[\s-]*back|stereo[\s-]*mix|what (?:u|you) hear|wave out|virtual|"
    r"vb[\s-]*audio|voicemeeter|cable[\s-]*(?:[a-z][\s-]*)?(?:input|output)|"
    r"nvidia broadcast|steelseries sonar|(?:立体声|立體聲)混[音频頻]|虚拟|虛擬|回环|回送",
    re.IGNORECASE,
)
_LINE_IN = re.compile(r"\bline[\s-]*in\b|s/pdif|线路输入|線路輸入", re.IGNORECASE)


def _sources(audio: pa.PyAudio):
    host = audio.get_host_api_info_by_type(pa.paWASAPI)
    for info in audio.get_device_info_generator():
        if (info["hostApi"] != host["index"] or not info["maxInputChannels"]
                or info["isLoopbackDevice"] or _ROUTED.search(info["name"]) or _LINE_IN.search(info["name"])):
            continue
        # Never silently open another input if Windows has reassigned the index.
        yield {
            "id": f"mic:{info['index']}:{info['name']}",
            "kind": "mic",
            "name": info["name"],
            "default": info["index"] == host["defaultInputDevice"],
        }, info


def devices() -> list[dict]:
    with pa.PyAudio() as audio:
        return [source for source, _ in _sources(audio)]


def physical_mic(device_id: str) -> bool:
    """Match the current WASAPI input by index AND name, never by prefix alone."""
    return any(d["kind"] == "mic" and d["id"] == device_id for d in devices())


def _outputs(audio: pa.PyAudio):
    host = audio.get_host_api_info_by_type(pa.paWASAPI)
    for info in audio.get_device_info_generator():
        if (info["hostApi"] != host["index"] or not info.get("maxOutputChannels")
                or info["isLoopbackDevice"] or _ROUTED.search(info["name"])):
            continue
        yield {
            "id": f"output:{info['index']}:{info['name']}",
            "kind": "output",
            "name": info["name"],
            "default": info["index"] == host["defaultOutputDevice"],
        }, info


def outputs() -> list[dict]:
    with pa.PyAudio() as audio:
        return [device for device, _ in _outputs(audio)]


def _play(device_id: str, pcm: np.ndarray, stop: threading.Event):
    # Blocking writes run on their own worker so the mic can keep delivering
    # samples. Short blocks bound cancellation latency and channel expansion.
    try:
        with pa.PyAudio() as audio:
            info = next((d for dest, d in _outputs(audio) if dest["id"] == device_id), None)
            if not info:
                raise RuntimeError("所选播放设备已断开，请刷新设备列表并重新选择。")
            rate = int(info["defaultSampleRate"])
            channels = info["maxOutputChannels"]
            size = round(rate * .02)
            samples = np.asarray(pcm, dtype=np.float32)
            if samples.ndim != 1 or not len(samples) or not np.isfinite(samples).all():
                raise ValueError("请先录制一段有效的语音。")
            if rate != 16000:
                samples = resample_poly(samples, rate, 16000)
            samples = np.clip(samples, -1, 1)
            if stop.is_set():
                return
            with audio.open(format=pa.paFloat32, channels=channels, rate=rate, output=True,
                            output_device_index=info["index"], frames_per_buffer=size) as stream:
                for offset in range(0, len(samples), size):
                    if stop.is_set():
                        break
                    block = samples[offset:offset + size]
                    stream.write(np.repeat(block, channels).tobytes())
    except OSError as exc:
        raise RuntimeError("无法播放录音，请检查 Windows 播放设备。") from exc


async def play(device_id: str, pcm: np.ndarray):
    """Play 16 kHz mono audio through the selected output. Close before returning."""
    stop = threading.Event()
    worker = asyncio.create_task(asyncio.to_thread(_play, device_id, pcm, stop))
    try:
        await asyncio.shield(worker)
    except asyncio.CancelledError:
        stop.set()
        with suppress(Exception):
            await worker
        raise


def _mono(block: bytes, channels: int) -> np.ndarray:
    pcm = np.frombuffer(block, dtype="<f4").reshape(-1, channels).mean(axis=1)
    if len(pcm) != SAMPLES:
        pcm = resample_poly(pcm, SAMPLES, len(pcm))
    return np.clip(pcm, -1, 1).astype(np.float32, copy=False)


async def frames(device_id: str) -> AsyncIterator[np.ndarray]:
    """Yield mono float32 at 16 kHz. Use contextlib.aclosing when exiting early."""
    loop = asyncio.get_running_loop()
    chunks: asyncio.Queue[bytes] = asyncio.Queue(maxsize=16)

    def offer(data):
        if chunks.full():
            chunks.get_nowait()  # Keep up with live speech after a stalled reader.
        chunks.put_nowait(data)

    def callback(data, frame_count, time_info, status):
        loop.call_soon_threadsafe(offer, data)
        return None, pa.paContinue

    try:
        with pa.PyAudio() as audio:
            info = next((d for src, d in _sources(audio) if src["id"] == device_id), None)
            if not info:
                raise RuntimeError("所选声音设备已断开，请刷新设备列表并重新选择。")
            rate = int(info["defaultSampleRate"])
            channels = info["maxInputChannels"]
            size = round(rate * PERIOD)
            block_bytes = size * channels * 4
            pending = bytearray()
            with audio.open(format=pa.paFloat32, channels=channels, rate=rate, input=True,
                            input_device_index=info["index"], frames_per_buffer=size,
                            stream_callback=callback) as stream:
                timeout = PERIOD
                while True:
                    try:
                        data = await asyncio.wait_for(chunks.get(), timeout)
                    except asyncio.TimeoutError:
                        # Some WASAPI inputs stop delivering packets at silence.
                        # Keep the end-of-speech timer running, including the tail.
                        if not stream.is_active():
                            raise RuntimeError("声音设备已断开，请重新选择。") from None
                        timeout = PERIOD
                        pending.extend(bytes(block_bytes - len(pending)))
                    else:
                        timeout = PERIOD * 3  # Allow normal callback jitter.
                        pending.extend(data)
                    while len(pending) >= block_bytes:
                        frame = _mono(pending[:block_bytes], channels)
                        del pending[:block_bytes]
                        yield frame
    except OSError as exc:
        raise RuntimeError("无法从所选设备收音，请检查设备连接和 Windows 麦克风权限。") from exc
