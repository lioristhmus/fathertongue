"""Read one synthesis request per line and write the current clip as mono PCM."""
import contextlib
import json
from pathlib import Path
import sys

import numpy as np
import soundfile as sf
from supertonic import TTS
from supertonic.config import SUPPORTED_LANGUAGES


def trim_padding(audio, rate):
    """Keep breathing room at both edges and all pauses inside the phrase."""
    # 10 ms windows ignore low-level synthesis noise at the edges. Keep
    # extra margin for unvoiced consonants and never splice within a word.
    frame = rate // 100
    if audio.size < frame * 2:
        return audio
    blocks = audio[:audio.size // frame * frame].reshape(-1, frame)
    power = np.mean(np.square(blocks), axis=1)
    active = power >= max(1e-9, power.max() * 0.01 ** 2)
    if not active.any():
        return audio
    start = max(0, int(active.argmax()) - 7) * frame
    end = min(audio.size, (active.size - int(active[::-1].argmax()) + 10) * frame)
    return audio[start:end]


def main():
    model_dir, output = map(Path, sys.argv[1:])
    with contextlib.redirect_stdout(sys.stderr):
        tts = TTS(model="supertonic-3", model_dir=model_dir, auto_download=False,
                  intra_op_num_threads=4, inter_op_num_threads=1)
    styles = {}
    for line in sys.stdin:
        try:
            request = json.loads(line)
            language, text, voice = (request[key] for key in ("language", "text", "voice"))
            if language not in SUPPORTED_LANGUAGES or voice not in tts.voice_style_names:
                raise ValueError("Unsupported language or voice")
            if not isinstance(text, str) or not text.strip() or len(text) > 1400:
                raise ValueError("Invalid cue length")
            if voice not in styles:
                styles[voice] = tts.get_voice_style(voice)
            speed = request.get("liveSpeed")
            options = {}
            if speed is not None:
                if type(speed) not in (int, float) or not 1.0 <= speed <= 1.3:
                    raise ValueError("Invalid live speech speed")
                options = {"speed": speed, "total_steps": 6 if speed >= 1.15 else 8}
            with contextlib.redirect_stdout(sys.stderr):
                waveform, _ = tts.synthesize(text, voice_style=styles[voice], lang=language, **options)
            audio = waveform.reshape(-1)
            if not 0 < audio.size <= tts.sample_rate * 30 or not np.all(np.isfinite(audio)):
                raise ValueError("Invalid audio")
            if np.max(np.abs(audio)) < 0.001:
                raise ValueError("Silent audio")
            if speed is not None:
                audio = trim_padding(audio, tts.sample_rate)
            sf.write(output, audio, tts.sample_rate, subtype="PCM_16")
            print('{"ready":true}', flush=True)
        except (KeyError, TypeError, ValueError, RuntimeError):
            print('{"ready":false}', flush=True)


if __name__ == "__main__":
    main()
