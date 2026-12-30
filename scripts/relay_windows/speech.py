"""Cut live PCM at pauses and send occasional updates before a phrase ends."""

from collections import deque
from pathlib import Path
import wave

import numpy as np
import webrtcvad
from scipy.signal import resample_poly

RESOURCES = Path(__file__).resolve().parents[2] / "vendor/relay/Resources"


def sample_audio(path):
    with wave.open(str(path), "rb") as source:
        pcm = np.frombuffer(source.readframes(source.getnframes()), dtype="<i2")
        return resample_poly(pcm.astype(np.float32) / 32768, 16000, source.getframerate())


class Phrases:
    # Each input is 30 ms. Keep the consonants just before VAD kicks in.
    def __init__(self):
        self.vad = webrtcvad.Vad(2)
        self.lead = deque(maxlen=9)
        self.frames = []
        self.voiced = self.pause = 0
        self.noise = deque(maxlen=80)
        self.threshold = .0005

    def feed(self, frame, rms):
        # Quiet external speakers can sit far below direct microphone speech.
        # Boost only the VAD copy and keep the original for the level meter.
        gain = min(8, 1 / max(float(np.max(np.abs(frame))), .001))
        detected = self.vad.is_speech((frame * (32767 * gain)).astype("<i2").tobytes(), 16000)
        voice = detected and rms > self.threshold
        if not self.frames:
            if not voice:
                self.noise.append(rms)
                if len(self.noise) >= 15:
                    self.threshold = max(.0005, 1.8 * float(np.median(self.noise)))
                self.lead.append(frame)
                return
            self.frames.extend(self.lead)
            self.lead.clear()
        self.frames.append(frame)
        self.voiced += int(voice)
        self.pause = 0 if voice else self.pause + 1
        if self.pause >= 19 or len(self.frames) >= 600:
            return self.finish()
        if self.voiced >= 12 and not self.pause and len(self.frames) % 42 == 0:
            return False, np.concatenate(self.frames)

    def finish(self):
        result = (True, np.concatenate(self.frames)) if self.voiced >= 7 else None
        self.frames = []
        self.voiced = self.pause = 0
        return result
