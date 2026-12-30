"""Run the physical test sessions with two independent, simulated microphone takes."""

import asyncio
import unittest
from unittest.mock import AsyncMock, Mock, call, patch

import numpy as np

import server
from capture import SAMPLES
from speech import RESOURCES, sample_audio


MIC = "mic:4:Microphone"
SPEAKER = "output:6:Speakers"


class AcousticTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.recording = server.Recording()
        self.events = []
        self.playing = asyncio.Event()
        self.finished = asyncio.Event()
        self.speaker_closed = asyncio.Event()
        self.mic_closed = asyncio.Event()

        pcm = sample_audio(RESOURCES / "PracticeClips/Function.wav")
        self.original = np.pad(pcm, (0, -len(pcm) % SAMPLES))
        # A 90 ms delay, attenuation and unique background noise make the
        # second take distinguishable even after the recognizer's gain stage.
        delayed = np.pad(self.original, (3 * SAMPLES, 0))
        noise = np.random.default_rng(42).normal(0, .0002, len(delayed))
        self.echo = (.32 * delayed + noise).astype(np.float32)

        self.model = Mock(device="cpu")
        self.model.transcribe.return_value = "How should I test this function?"
        self.model.generate.side_effect = lambda prompt, emit, stop: emit("先测试边界条件。")
        runtime = server.Runtime()
        runtime.models = AsyncMock(return_value=self.model)
        self.replace(server, "runtime", runtime)
        self.replace(server.capture, "physical_mic", Mock(side_effect=lambda mic: mic == MIC))
        self.replace(server.capture, "outputs", Mock(return_value=[{"id": SPEAKER}]))
        self.replace(server.capture, "frames", Mock(side_effect=[self.first_take(), self.room()]))
        self.replace(server.capture, "play", AsyncMock(side_effect=self.play))

    def replace(self, obj, name, value):
        manager = patch.object(obj, name, value)
        manager.start()
        self.addCleanup(manager.stop)

    async def send(self, kind, **fields):
        self.events.append({"type": kind, **fields})

    async def first_take(self):
        blocks = self.original.reshape(-1, SAMPLES)
        for block in blocks[:-1]:
            yield block
        self.recording.finish.set()
        yield blocks[-1]
        self.fail("The finish command should close the first microphone stream")

    async def play(self, output, pcm):
        self.playing.set()
        try:
            await self.finished.wait()
        finally:
            self.speaker_closed.set()

    async def room(self):
        silence = np.zeros(SAMPLES, np.float32)
        try:
            # Only deliver the delayed signal once playback actually starts.
            while not self.playing.is_set():
                await asyncio.sleep(0)
                if not self.playing.is_set():
                    yield silence
            for block in self.echo.reshape(-1, SAMPLES):
                await asyncio.sleep(0)
                yield block
            self.finished.set()
            while True:
                await asyncio.sleep(0)
                yield silence
        finally:
            self.mic_closed.set()

    def session(self, mode, device):
        return server.Session(self.send, device, "auto", "zh", mode=mode,
                              recording=self.recording)

    async def record(self):
        await asyncio.wait_for(self.session("record", MIC).run(), 3)
        self.assertEqual([e["type"] for e in self.events if e["type"] != "level"],
                         ["recording", "recorded", "stopped"])
        np.testing.assert_array_equal(self.recording.samples, self.original)
        server.runtime.models.assert_not_awaited()
        server.capture.play.assert_not_awaited()
        self.assert_no_inference()
        self.events.clear()

    def assert_no_inference(self):
        self.model.transcribe.assert_not_called()
        self.model.generate.assert_not_called()
        self.assertFalse(any(e["type"] in {"partial", "transcript", "answer"}
                             for e in self.events))

    async def test_only_the_second_microphone_take_reaches_recognition_and_answer(self):
        await self.record()
        await asyncio.wait_for(self.session("test", SPEAKER).run(), 3)
        self.assertEqual(server.capture.frames.call_args_list, [call(MIC), call(MIC)])
        server.capture.play.assert_awaited_once()
        output, played = server.capture.play.await_args.args
        self.assertEqual(output, SPEAKER)
        np.testing.assert_array_equal(played, self.original)

        stages = [e for e in self.events if e["type"] != "level" and e.get("done", True)]
        self.assertEqual([e["type"] for e in stages],
                         ["loading", "calibrating", "playing", "measured",
                          "transcript", "answer", "stopped"])
        self.assertGreater(stages[3]["signal"], stages[3]["noise"])
        self.assertAlmostEqual(stages[3]["peak"], 20 * np.log10(np.max(np.abs(self.echo))), 1)
        self.model.transcribe.assert_called_once()
        audio, language = self.model.transcribe.call_args.args
        self.assertEqual(language, "auto")
        # Check every sample, allowing for gain and the quiet tail after playback.
        expected = np.pad(self.echo, (0, len(audio) - len(self.echo)))
        np.testing.assert_allclose(audio / np.max(np.abs(audio)),
                                   expected / np.max(np.abs(expected)), atol=1e-6)
        self.assertEqual(stages[4]["text"], self.model.transcribe.return_value)
        self.model.generate.assert_called_once()
        prompt = self.model.generate.call_args.args[0]
        self.assertIn(stages[4]["text"], prompt[-1]["content"])
        self.assertEqual(stages[5]["text"], "先测试边界条件。")

    async def test_quiet_question_playback_gain_is_capped_without_changing_original(self):
        self.original *= .01
        self.echo *= .2  # Same room response to the boosted, still quieter question.
        await self.record()
        saved = self.recording.samples.copy()
        await asyncio.wait_for(self.session("test", SPEAKER).run(), 3)
        server.capture.play.assert_awaited_once()
        played = server.capture.play.await_args.args[1]
        np.testing.assert_allclose(played, saved * 20, atol=1e-7)
        np.testing.assert_array_equal(self.recording.samples, saved)
        self.model.transcribe.assert_called_once()

    async def test_virtual_input_cannot_record(self):
        for device in ("system:5:Speakers", "mic:7:Stereo Mix"):
            with self.subTest(device=device):
                await self.session("record", device).run()
                self.assertIn("物理麦克风", self.events[-2]["message"])
                self.assertIsNone(self.recording.samples)
        server.capture.frames.assert_not_called()
        server.capture.play.assert_not_awaited()
        self.assert_no_inference()

    async def test_output_and_microphone_are_revalidated_before_replay(self):
        await self.record()
        await self.session("test", "output:9:Virtual Cable").run()
        self.assertIn("外放设备", self.events[-2]["message"])
        server.capture.physical_mic.side_effect = lambda mic: False
        await self.session("test", SPEAKER).run()
        self.assertIn("物理麦克风", self.events[-2]["message"])
        server.capture.frames.assert_called_once_with(MIC)
        server.capture.play.assert_not_awaited()
        self.assert_no_inference()

    async def test_silent_original_is_not_saved_for_playback(self):
        self.original.fill(0)
        await asyncio.wait_for(self.session("record", MIC).run(), 3)
        self.assertIn("无声", self.events[-2]["message"])
        self.assertIsNone(self.recording.samples)
        server.capture.play.assert_not_awaited()
        self.assert_no_inference()

    async def test_silent_room_never_falls_back_to_the_original(self):
        await self.record()
        self.echo.fill(0)
        await asyncio.wait_for(self.session("test", SPEAKER).run(), 3)
        measured = next(e for e in self.events if e["type"] == "measured")
        self.assertEqual(measured["signal"], measured["noise"])
        self.assertIn("没有听清", self.events[-2]["message"])
        self.assert_no_inference()

    async def test_unrelated_speech_cannot_substitute_for_speaker_playback(self):
        await self.record()
        other = sample_audio(RESOURCES / "PracticeClips/Change.wav")
        self.echo = .32 * np.pad(other, (0, -len(other) % SAMPLES))
        await asyncio.wait_for(self.session("test", SPEAKER).run(), 3)
        measured = next(e for e in self.events if e["type"] == "measured")
        self.assertGreater(measured["signal"], -50)
        self.assertEqual([e["type"] for e in self.events[-2:]], ["error", "stopped"])
        self.assertIn("不匹配", self.events[-2]["message"])
        self.assert_no_inference()

    async def test_cancel_during_playback_closes_both_streams(self):
        await self.record()
        task = asyncio.create_task(self.session("test", SPEAKER).run())
        await asyncio.wait_for(self.playing.wait(), 3)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        self.assertFalse(self.finished.is_set())
        self.assertTrue(self.mic_closed.is_set())
        self.assertTrue(self.speaker_closed.is_set())
        self.assertEqual(self.events[-1]["type"], "stopped")
        self.assert_no_inference()


if __name__ == "__main__":
    unittest.main()
