"""Exercise the actual speech boundary logic with a deterministic model stub."""

import asyncio
import unittest
from unittest.mock import AsyncMock, patch

import numpy as np

import server
from speech import RESOURCES, sample_audio


class FakeModels:
    device = "cpu"

    def __init__(self, phrases):
        self.phrases = iter(phrases)
        self.prompts = []

    def transcribe(self, pcm, _):
        return next(self.phrases)

    def generate(self, prompt, emit, _):
        self.prompts.append(prompt)
        emit("Use an ")
        emit("atomic operation.")


class SessionTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.events = []
        self.ready = asyncio.Event()

        async def send(kind, **fields):
            self.events.append({"type": kind, **fields})
            if kind == "listening":
                self.ready.set()

        self.session = server.Session(send, "test", "en", "en")
        self.models = FakeModels([])
        self.manager = patch.object(server.runtime, "models", AsyncMock(return_value=self.models))
        self.manager.start()
        self.addCleanup(self.manager.stop)

    async def asyncTearDown(self):
        if server.runtime.idle:
            server.runtime.idle.cancel()

    async def test_voice_activity_card_and_generated_follow_up(self):
        self.models.phrases = iter(["How would you design a rate limiter?",
                                    "What if requests arrive simultaneously?"])

        async def stream(_):
            # Feed two phrases without yielding to ASR. This simulates a slow
            # recognizer, where partials can be skipped but final turns cannot.
            for clip in ("Practice.wav", "PracticeClips/Race.wav"):
                pcm = sample_audio(RESOURCES / clip)
                for i in range(0, len(pcm) - 480, 480):
                    yield pcm[i:i + 480]
                for _ in range(35):
                    yield np.zeros(480, dtype=np.float32)

        with patch.object(server.capture, "frames", stream):
            await asyncio.wait_for(self.session.run(), 4)
        answers = [event for event in self.events if event["type"] == "answer" and event["done"]]
        self.assertEqual([e["source"] for e in answers], ["card", "model"])
        self.assertIn("rate limiter", self.models.prompts[0][1]["content"])
        self.assertEqual(answers[-1]["text"], "Use an atomic operation.")
        self.assertEqual(self.events[-1]["type"], "stopped")

    async def test_stop_releases_device_and_forgets_session(self):
        closed = asyncio.Event()

        async def stream(_):
            try:
                yield np.zeros(480, np.float32)
                await asyncio.Event().wait()
            finally:
                closed.set()

        with patch.object(server.capture, "frames", stream):
            task = asyncio.create_task(self.session.run())
            await asyncio.wait_for(self.ready.wait(), 2)
            self.session.turns.append({"text": "private"})
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await task
        self.assertTrue(closed.is_set())
        self.assertFalse(self.session.turns)
        self.assertTrue(self.session.clips.empty())
        self.assertIsNone(self.session.models)
        self.assertFalse(any(e["type"] == "transcript" for e in self.events))
        self.assertEqual(self.events[-1]["type"], "stopped")

    async def test_quiet_speaker_with_low_room_noise(self):
        self.models.phrases = iter(["How would you design a rate limiter?"])
        rng = np.random.default_rng(77)
        voice = sample_audio(RESOURCES / "Practice.wav") * .005
        room = np.pad(voice, (16000, 16000))
        room += rng.normal(0, .0002, len(room))

        async def stream(_):
            for i in range(0, len(room) - 480, 480):
                yield room[i:i + 480]

        with patch.object(server.capture, "frames", stream):
            await asyncio.wait_for(self.session.run(), 4)
        transcripts = [e for e in self.events if e["type"] == "transcript"]
        self.assertEqual(len(transcripts), 1)
        self.assertTrue(transcripts[0]["question"])
        self.assertTrue(any(e.get("source") == "card" for e in self.events))
