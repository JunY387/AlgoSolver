"""Synthetic WASAPI callbacks only. These tests never open a real audio input."""

import asyncio
import unittest
from contextlib import aclosing
from unittest.mock import MagicMock, patch

import numpy as np

import capture


class CaptureTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        manager = patch.object(capture.pa, "PyAudio")
        self.addCleanup(manager.stop)
        self.audio = manager.start().return_value
        self.audio.__enter__.return_value = self.audio
        self.audio.get_host_api_info_by_type.return_value = {"index": 2, "defaultInputDevice": 4}
        self.audio.get_default_wasapi_loopback.return_value = {"index": 5}
        self.mic = dict(index=4, name="Mic", maxInputChannels=1, defaultSampleRate=16000,
                        isLoopbackDevice=False, hostApi=2)
        self.system = dict(self.mic, index=5, name="Output [Loopback]", maxInputChannels=2,
                           defaultSampleRate=48000, isLoopbackDevice=True)
        self.audio.get_device_info_generator.return_value = [
            self.mic, self.system, dict(self.mic, hostApi=0),
        ]
        self.stream = MagicMock()
        self.stream.__enter__.return_value = self.stream
        self.audio.open.return_value = self.stream

    def test_only_wasapi_sources(self):
        mic, system = capture.devices()
        self.assertEqual((mic["kind"], mic["default"]), ("mic", True))
        self.assertEqual((system["kind"], system["name"], system["default"]), ("system", "Output", True))
        self.audio.open.assert_not_called()

    def test_mono_and_resampling(self):
        for rate in (16000, 44100, 48000, 96000):
            t = np.arange(round(rate * .03)) / rate
            stereo = np.column_stack((np.sin(2 * np.pi * 500 * t), np.zeros_like(t)))
            frame = capture._mono(stereo.astype("<f4").tobytes(), 2)
            self.assertEqual(frame.shape, (480,))
            self.assertEqual(frame.dtype, np.float32)
            expected = .5 * np.sin(2 * np.pi * 500 * np.arange(480) / 16000)
            np.testing.assert_allclose(frame[16:-16], expected[16:-16], atol=.002)

    async def test_partial_packet_then_silence_and_close(self):
        def open_stream(**kwargs):
            self.assertEqual(kwargs["input_device_index"], 5)
            self.assertEqual(kwargs["frames_per_buffer"], 1440)
            callback = kwargs["stream_callback"]
            callback(np.full((2160, 2), .25, "<f4").tobytes(), 2160, {}, 0)
            return self.stream

        self.audio.open.side_effect = open_stream
        async with aclosing(capture.frames(capture.devices()[1]["id"])) as source:
            np.testing.assert_allclose((await anext(source))[20:-20], .25, atol=.002)
            tail = await asyncio.wait_for(anext(source), .5)
            np.testing.assert_allclose(tail[20:220], .25, atol=.002)
            np.testing.assert_array_equal(tail[260:], 0)
            np.testing.assert_array_equal(await asyncio.wait_for(anext(source), .5), 0)
        self.stream.__exit__.assert_called_once()

    async def test_stale_id_does_not_open_a_replacement(self):
        old = capture.devices()[0]["id"]
        self.mic["name"] = "Other mic"
        with self.assertRaisesRegex(RuntimeError, "断开"):
            await anext(capture.frames(old))
        self.audio.open.assert_not_called()

    async def test_disconnection_closes_stream(self):
        self.stream.is_active.return_value = False
        with self.assertRaisesRegex(RuntimeError, "断开"):
            await anext(capture.frames(capture.devices()[1]["id"]))
        self.stream.__exit__.assert_called_once()

    async def test_cancel_closes_stream(self):
        pending = asyncio.create_task(anext(capture.frames(capture.devices()[0]["id"])))
        await asyncio.sleep(0)
        pending.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await pending
        self.stream.__exit__.assert_called_once()


if __name__ == "__main__":
    unittest.main()
