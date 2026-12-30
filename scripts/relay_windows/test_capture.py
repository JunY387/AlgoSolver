"""Synthetic WASAPI endpoints only. No real recording or playback."""

import asyncio
import threading
import time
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
        self.audio.get_host_api_info_by_type.return_value = dict(
            index=2, defaultInputDevice=4, defaultOutputDevice=6)
        self.mic = dict(index=4, name="Mic", maxInputChannels=1, defaultSampleRate=16000,
                        isLoopbackDevice=False, hostApi=2)
        self.system = dict(self.mic, index=5, name="Output [Loopback]", maxInputChannels=2,
                           defaultSampleRate=48000, isLoopbackDevice=True)
        self.output = dict(self.mic, index=6, name="Speakers", maxInputChannels=0,
                           maxOutputChannels=2, defaultSampleRate=48000)
        self.audio.get_device_info_generator.return_value = [
            self.mic, self.system, self.output, dict(self.mic, hostApi=0), dict(self.output, hostApi=0),
        ]
        self.stream = MagicMock()
        self.stream.__enter__.return_value = self.stream
        self.audio.open.return_value = self.stream

    def test_only_wasapi_mics(self):
        mic, = capture.devices()
        self.assertEqual((mic["kind"], mic["default"]), ("mic", True))
        self.audio.open.assert_not_called()

    def test_reject_routed_inputs_and_fake_mic_ids(self):
        mic, = capture.devices()
        self.assertTrue(capture.physical_mic(mic["id"]))
        self.assertFalse(capture.physical_mic("system:5:Output"))
        self.assertFalse(capture.physical_mic("mic:5:Output [Loopback]"))
        for name in ["Stereo Mix (Realtek)", "立体声混音", "CABLE Output", "VB-Audio Virtual Cable",
                     "Loopback", "Line In", "Voicemeeter Out B1", "What U Hear"]:
            self.mic["name"] = name
            self.assertFalse(capture.physical_mic("mic:4:" + name))
        self.assertFalse(capture.physical_mic(mic["id"]))
        self.audio.open.assert_not_called()

    def test_only_output_endpoints(self):
        self.audio.get_device_info_generator.return_value.extend([
            dict(self.output, name="CABLE Input"), dict(self.output, isLoopbackDevice=True),
        ])
        self.assertEqual(capture.outputs(), [
            dict(id="output:6:Speakers", name="Speakers", kind="output", default=True),
        ])
        self.audio.open.assert_not_called()

    async def test_stale_or_input_id_never_plays(self):
        self.output["name"] = "Different"
        for bad in ["output:6:Speakers", "mic:4:Mic", "system:5:Output"]:
            with self.assertRaisesRegex(RuntimeError, "断开"):
                await capture.play(bad, np.ones(480, np.float32))
        self.audio.open.assert_not_called()

    async def test_output_resampling_and_final_short_block(self):
        # 50 ms includes two full blocks and a 10 ms tail.
        pcm = .25 * np.sin(2 * np.pi * 400 * np.arange(800) / 16000)
        await capture.play("output:6:Speakers", pcm.astype(np.float32))
        kwargs = self.audio.open.call_args.kwargs
        self.assertEqual(kwargs["output_device_index"], 6)
        self.assertEqual(kwargs["frames_per_buffer"], 960)
        self.assertTrue(kwargs["output"])
        blocks = [np.frombuffer(c.args[0], "<f4").reshape(-1, 2)
                  for c in self.stream.write.call_args_list]
        self.assertEqual([len(block) for block in blocks], [960, 960, 480])
        audio = np.concatenate(blocks)
        np.testing.assert_array_equal(audio[:, 0], audio[:, 1])
        expected = .25 * np.sin(2 * np.pi * 400 * np.arange(2400) / 48000)
        np.testing.assert_allclose(audio[48:-48, 0], expected[48:-48], atol=.002)
        self.stream.__exit__.assert_called_once()

    async def test_output_error_releases_stream(self):
        self.stream.write.side_effect = OSError("Output detached")
        with self.assertRaisesRegex(RuntimeError, "无法播放"):
            await capture.play("output:6:Speakers", np.zeros(480, np.float32))
        self.stream.__exit__.assert_called_once()

    async def test_mic_runs_during_play_and_cancel_closes_both(self):
        started = asyncio.Event()
        loop = asyncio.get_running_loop()
        writer = MagicMock()
        writer.__enter__.return_value = writer
        input_callback = None

        def open_stream(**kwargs):
            nonlocal input_callback
            if kwargs.get("output"):
                return writer
            input_callback = kwargs["stream_callback"]
            return self.stream

        def write(_):
            self.assertNotEqual(threading.get_ident(), main_thread)
            loop.call_soon_threadsafe(started.set)
            input_callback(np.full(480, .125, "<f4").tobytes(), 480, {}, 0)
            time.sleep(.02)

        main_thread = threading.get_ident()
        writer.write.side_effect = write
        self.audio.open.side_effect = open_stream
        async with aclosing(capture.frames("mic:4:Mic")) as source:
            await anext(source)
            task = asyncio.create_task(capture.play("output:6:Speakers", np.zeros(16000, np.float32)))
            await asyncio.wait_for(started.wait(), 1)
            np.testing.assert_array_equal(await anext(source), .125)
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(task, .5)
            writer.__exit__.assert_called_once()
            self.stream.__exit__.assert_not_called()
        self.stream.__exit__.assert_called_once()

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
        self.mic.update(defaultSampleRate=48000, maxInputChannels=2)
        def open_stream(**kwargs):
            self.assertEqual(kwargs["input_device_index"], 4)
            self.assertEqual(kwargs["frames_per_buffer"], 1440)
            callback = kwargs["stream_callback"]
            callback(np.full((2160, 2), .25, "<f4").tobytes(), 2160, {}, 0)
            return self.stream

        self.audio.open.side_effect = open_stream
        async with aclosing(capture.frames(capture.devices()[0]["id"])) as source:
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
            await anext(capture.frames(capture.devices()[0]["id"]))
        self.stream.__exit__.assert_called_once()

    async def test_no_live_loopback_even_if_requested_directly(self):
        for device in ("system:5:Output", "mic:5:Output [Loopback]"):
            with self.assertRaisesRegex(RuntimeError, "断开"):
                await anext(capture.frames(device))
        self.audio.open.assert_not_called()

    async def test_cancel_closes_stream(self):
        pending = asyncio.create_task(anext(capture.frames(capture.devices()[0]["id"])))
        await asyncio.sleep(0)
        pending.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await pending
        self.stream.__exit__.assert_called_once()


if __name__ == "__main__":
    unittest.main()
