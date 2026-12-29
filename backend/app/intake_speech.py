"""Local speech-to-text for English and Bangla intake."""

import subprocess
from functools import lru_cache
from threading import Lock

import numpy as np

from app.config import get_settings
from app.files import MAX_BYTES, MAX_SECONDS, sniff

SPEECH_LOCK = Lock()


@lru_cache(maxsize=2)
def speech_model(language: str):
    from faster_whisper import WhisperModel

    settings = get_settings()
    model = settings.bangla_whisper_model if language == "bn" else settings.english_whisper_model
    return WhisperModel(model, device="cpu", compute_type="int8", cpu_threads=2)


def transcribe(contents: bytes, language: str) -> str:
    if len(contents) > MAX_BYTES["VOICE"] or sniff(contents, voice=True) is None:
        raise ValueError("Upload a supported voice recording up to 10 MB.")
    # Decode the audio stream only and bound the decoded size before inference.
    max_duration = MAX_SECONDS["VOICE"]
    decoded = subprocess.run(
        [
            "ffmpeg",
            "-nostdin",
            "-v",
            "error",
            "-i",
            "pipe:0",
            "-map",
            "0:a:0",
            "-t",
            str(max_duration + 1),
            "-ac",
            "1",
            "-ar",
            "16000",
            "-f",
            "s16le",
            "pipe:1",
        ],
        input=contents,
        capture_output=True,
        timeout=10,
        check=False,
    )
    if decoded.returncode or not decoded.stdout:
        raise ValueError("The recording could not be read.")
    if len(decoded.stdout) > max_duration * 16000 * 2:
        raise ValueError("Voice recordings can be up to 3 minutes.")
    samples = np.frombuffer(decoded.stdout, dtype="<i2").astype(np.float32) / 32768
    if not SPEECH_LOCK.acquire(blocking=False):
        raise RuntimeError("Voice transcription is busy.")
    try:
        segments, _ = speech_model(language).transcribe(
            samples,
            language=language,
            vad_filter=True,
            beam_size=1,
            temperature=0.0,
            condition_on_previous_text=False,
            max_new_tokens=128,
            without_timestamps=True,
        )
        return " ".join(segment.text.strip() for segment in segments)[:5000].strip()
    finally:
        SPEECH_LOCK.release()
