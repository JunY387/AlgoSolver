"""Loopback-only WebSocket for a single, explicitly started Relay session."""

import asyncio
from contextlib import aclosing, suppress
import gc
import json
import os
import sys
import threading
import time

import numpy as np
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

import background
import capture
from acoustic import Recording, meter
from dialogue import match_card, messages, should_answer
from models import LocalModels
from pairing import Pairing
from speech import Phrases, RESOURCES, sample_audio


async def sample_frames(personal=False):
    # Feed a real voice clip at its original speed. No transcript is supplied.
    clip = "Introduction.wav" if personal else "Function.wav"
    audio = sample_audio(RESOURCES / "PracticeClips" / clip)
    for i in range(0, len(audio), capture.SAMPLES):
        block = audio[i:i + capture.SAMPLES]
        yield np.pad(block, (0, capture.SAMPLES - len(block)))
        await asyncio.sleep(capture.PERIOD)


class Runtime:
    def __init__(self):
        self.active = None
        self.devices = []
        self.outputs = []
        self.load = None
        self.idle = None
        self.asr_lock = threading.Lock()
        self.llm_lock = threading.Lock()

    async def models(self):
        if self.idle:
            self.idle.cancel()
        if self.load is None:
            self.load = asyncio.create_task(asyncio.to_thread(LocalModels))
        try:
            return await asyncio.shield(self.load)
        except Exception:
            self.load = None
            raise RuntimeError("无法加载本地模型，请检查安装、显存和模型缓存。") from None

    def release(self):
        if self.active or self.load is None:
            return
        if not self.load.done():
            self.idle = asyncio.get_running_loop().call_later(30, self.release)
            return
        import torch
        self.load.exception()
        self.load = None
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()


runtime = Runtime()


class Session:
    def __init__(self, send, device, listen, language, *, mode="start", recording=None, candidate=None):
        self.send = send
        self.device = device
        self.listen = listen
        self.language = language
        self.mode = mode
        self.recording = recording
        self.background = background.prepare(candidate) if mode in ("start", "test") else []
        self.personal_sample = device == "sample" and candidate is not None
        self.clips = asyncio.Queue(maxsize=8)
        self.questions = asyncio.Queue(maxsize=8)
        self.turns = []
        self.pending = set()
        self.cancelled = threading.Event()
        self.listening = False

    async def read_audio(self):
        if self.mode == "test":
            # Only the second take from the physical microphone reaches Whisper.
            audio = await self.recording.measure(self.device, self.send, self.models.device.upper())
            await self.clips.put((True, audio))
            await self.clips.put(None)
            return
        speech = Phrases()
        source = sample_frames(self.personal_sample) if self.device == "sample" else capture.frames(self.device)
        last_meter = 0
        async with aclosing(source):
            async for frame in source:
                if not self.listening:
                    await self.send("listening", backend=self.models.device.upper())
                    self.listening = True
                rms = float(np.sqrt(np.mean(frame ** 2)))
                now = time.monotonic()
                if now - last_meter >= .1:
                    await self.send("level", value=meter(rms))
                    last_meter = now
                clip = speech.feed(frame, rms)
                if clip and (clip[0] or self.clips.empty()):
                    if self.clips.full():
                        # Keep listening even if slow CPU inference falls behind.
                        self.clips.get_nowait()
                        await self.send("error", message="转写速度较慢，已跳过一段积压的语音。")
                    self.clips.put_nowait(clip)
        self.listening = False
        tail = speech.finish()
        if tail:
            await self.clips.put(tail)
        await self.clips.put(None)

    async def ask(self, turn):
        if turn["id"] in self.pending:
            return
        if self.questions.full():
            await self.send("error", id=turn["id"], message="待回答的问题较多，请稍后点击这句转写重试。")
            return
        self.pending.add(turn["id"])
        turn["question"] = True
        self.questions.put_nowait(turn)

    def transcribe(self, pcm):
        with runtime.asr_lock:
            if not self.cancelled.is_set():
                return self.models.transcribe(pcm, self.listen)

    async def recognize(self):
        number = 0
        while (clip := await self.clips.get()) is not None:
            final, pcm = clip
            if not final and not self.clips.empty():
                continue
            text = await asyncio.to_thread(self.transcribe, pcm)
            if not text and self.mode == "test":
                raise RuntimeError("未能识别回放的问题，请靠近扬声器后重测。")
            if not final or not text:
                await self.send("partial", text=text or "")
                continue
            number += 1
            question = self.mode == "test" or should_answer(text, any(t["question"] for t in self.turns[-6:]))
            turn = dict(id=number, text=text, question=question, answer="")
            self.turns.append(turn)
            self.turns = self.turns[-80:]
            await self.send("transcript", id=number, text=text, question=question)
            if question:
                await self.ask(turn)
        await self.questions.put(None)

    async def generate(self, turn):
        prior = [item for item in self.turns if item["id"] < turn["id"]]
        evidence = background.select(self.background, turn["text"], prior)
        prompt = messages(turn["text"], prior, self.language, evidence)
        loop = asyncio.get_running_loop()
        chunks = asyncio.Queue()

        def emit(text):
            loop.call_soon_threadsafe(chunks.put_nowait, text)

        def infer():
            try:
                with runtime.llm_lock:
                    if not self.cancelled.is_set():
                        self.models.generate(prompt, emit, self.cancelled)
            finally:
                emit(None)

        job = asyncio.create_task(asyncio.to_thread(infer))
        try:
            while (chunk := await chunks.get()) is not None:
                turn["answer"] += chunk
                await self.send("answer", id=turn["id"], text=turn["answer"], source="model", done=False)
            await job
        finally:
            job.cancel()

    async def answer(self):
        while (turn := await self.questions.get()) is not None:
            card = match_card(turn["text"]) if self.language == "en" else None
            if card and card["kind"] != "Behavioral":
                turn["answer"] = card["answer"]
                source = "card"
            else:
                source = "model"
                turn["answer"] = ""
                await self.generate(turn)
            self.pending.discard(turn["id"])
            await self.send("answer", id=turn["id"], text=turn["answer"], source=source, done=True)

    async def run(self):
        jobs = []
        try:
            if self.mode == "record":
                await self.recording.record(self.device, self.send)
                return
            await self.send("loading")
            self.models = await runtime.models()
            jobs = [asyncio.create_task(work()) for work in (self.read_audio, self.recognize, self.answer)]
            await asyncio.gather(*jobs)
        except ConnectionClosed:
            pass
        except Exception as error:
            # Never echo raw model errors, audio or transcripts to logs.
            print(f"Relay session failed: {type(error).__name__}", flush=True)
            message = (str(error) if isinstance(error, RuntimeError) and str(error).startswith(
                ("无法", "所选", "声音", "请", "外放", "录音", "没有", "麦克风", "未能"))
                else "收音或本地推理中断，请检查音频设备和可用显存后重试。")
            with suppress(ConnectionClosed):
                await self.send("error", message=message)
        finally:
            self.cancelled.set()
            self.listening = False
            for job in jobs:
                job.cancel()
            try:
                await asyncio.gather(*jobs, return_exceptions=True)
            finally:
                for queue in (self.clips, self.questions):
                    while not queue.empty():
                        queue.get_nowait()
                self.turns.clear()
                self.background.clear()
                self.models = None
                runtime.active = None
                if runtime.idle:
                    runtime.idle.cancel()
                if runtime.load:
                    runtime.idle = asyncio.get_running_loop().call_later(120, runtime.release)
            with suppress(ConnectionClosed):
                await self.send("stopped")


async def handle(socket):
    if socket.request.path != "/relay":
        return await socket.close(1008)

    async def send(kind, **fields):
        await socket.send(json.dumps(dict(type=kind, **fields), ensure_ascii=False))

    async def list_devices():
        # PortAudio initialization and termination must not overlap. Keep them
        # on the capture thread and reuse the snapshot while its stream is open.
        if runtime.active is None:
            try:
                runtime.devices = capture.devices()
                runtime.outputs = capture.outputs()
            except (OSError, ValueError, RuntimeError):
                runtime.devices = []
                runtime.outputs = []
        await send("ready", devices=runtime.devices, outputs=runtime.outputs)

    session = task = None
    recording = Recording()
    share = Pairing(send)

    async def stop():
        if task and not task.done():
            if not session.cancelled.is_set():
                task.cancel()
            with suppress(asyncio.CancelledError):
                await task
            # A task cancelled before its first instruction cannot run its finally.
            if runtime.active is session:
                session.background.clear()
                runtime.active = None
                with suppress(ConnectionClosed):
                    await send("stopped")

    try:
        await list_devices()
        async for raw in socket:
            data = json.loads(raw)
            del raw  # Don't retain the last profile-bearing wire message when idle.
            if not isinstance(data, dict):
                break
            kind = data.get("type")
            if kind not in ("start", "test") or runtime.active:
                data.pop("background", None)
            if kind == "devices":
                await list_devices()
            elif kind == "share":
                await share.open()
            elif kind == "unshare":
                await share.close()
            elif kind == "snapshot" and isinstance(data.get("snapshot"), dict):
                await share.publish(data["snapshot"])
            elif kind == "clear" and (not task or task.done()):
                recording.clear()
            elif kind == "finish" and session and runtime.active is session and session.mode == "record":
                recording.finish.set()
            elif kind in ("start", "record", "test"):
                if runtime.active:
                    await send("error", message="已有页面在收音，请先在该页面停止。")
                    if runtime.active is not session:
                        await send("stopped")
                    continue
                device = data.get("device")
                listen, language = data.get("listen", "auto"), data.get("language", "en")
                if not isinstance(device, str) or listen not in ("auto", "en", "zh") or language not in ("en", "zh"):
                    break
                if kind == "start":
                    recording.clear()
                try:
                    session = Session(send, device, listen, language, mode=kind, recording=recording,
                                      candidate=data.pop("background", None))
                except ValueError:
                    await send("error", message="背景库格式有误或超过 160 KB，请检查资料或跳过背景库。")
                    await send("stopped")
                    continue
                runtime.active = session
                task = asyncio.create_task(session.run())
            elif kind == "stop":
                await stop()
            elif kind == "ask" and session and session.listening and runtime.active is session:
                turn = next((t for t in session.turns if t["id"] == data.get("id")), None)
                if turn:
                    await session.ask(turn)
    except (ConnectionClosed, ValueError):
        pass
    finally:
        await stop()
        recording.clear()
        with suppress(ConnectionClosed):
            await share.close()


async def main():
    # Only the locally served UI can request audio. No wildcard or null origins.
    origins = ["http://127.0.0.1:5173", "http://localhost:5173"]
    async with serve(handle, "127.0.0.1", 8766, origins=origins, max_size=256 * 1024,
                     compression=None, ping_interval=10, ping_timeout=10):
        print("Relay listening on 127.0.0.1:8766", flush=True)
        if "--parent" in sys.argv:
            # The pipe closes when the Node dev server exits, even on Windows.
            await asyncio.to_thread(sys.stdin.buffer.read)
        else:
            await asyncio.Future()


if __name__ == "__main__":
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
    with suppress(KeyboardInterrupt):
        asyncio.run(main())
