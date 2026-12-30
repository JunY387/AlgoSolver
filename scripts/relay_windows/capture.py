"""One explicitly selected WASAPI input or loopback, in 30 ms speech frames."""

import asyncio
from collections.abc import AsyncIterator

import numpy as np
import pyaudiowpatch as pa
from scipy.signal import resample_poly

SAMPLES = 480
PERIOD = SAMPLES / 16_000


def _sources(audio: pa.PyAudio):
    host = audio.get_host_api_info_by_type(pa.paWASAPI)
    try:
        default_loopback = audio.get_default_wasapi_loopback()["index"]
    except (LookupError, ValueError, OSError):
        default_loopback = -1  # A microphone may still be available.
    for info in audio.get_device_info_generator():
        if info["hostApi"] != host["index"] or not info["maxInputChannels"]:
            continue
        loopback = info["isLoopbackDevice"]
        kind = "system" if loopback else "mic"
        name = info["name"].removesuffix(" [Loopback]")
        default = default_loopback if loopback else host["defaultInputDevice"]
        # Never silently open another input if Windows has reassigned the index.
        yield {
            "id": f"{kind}:{info['index']}:{name}",
            "kind": kind,
            "name": name,
            "default": info["index"] == default,
        }, info


def devices() -> list[dict]:
    with pa.PyAudio() as audio:
        return [source for source, _ in _sources(audio)]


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
                        # WASAPI loopback may stop delivering packets at silence.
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
