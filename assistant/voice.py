"""Voice wake-word & speech-to-intent helper for the Inator AI Assistant."""

from __future__ import annotations

import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Callable


@dataclass(frozen=True)
class VoiceConfig:
    """Wake-word and local audio/STT binary configuration."""

    wake_word: str = "hey inator"
    recorder: str = "pw-record"
    stt_bin: str = "whisper-cli"
    tts_bin: str = "espeak-ng"


def strip_wake_word(transcript: str, wake_word: str = "hey inator") -> str | None:
    """Return the command after the wake word, or None if wake word was not spoken."""
    low = transcript.strip().lower()
    ww = wake_word.strip().lower()
    if not ww:
        return transcript.strip() or None
    idx = low.find(ww)
    if idx == -1:
        return None
    rest = transcript.strip()[idx + len(ww) :].lstrip(" ,.:;!?")
    return rest or None


def available_voice_backends(cfg: VoiceConfig | None = None) -> dict[str, bool]:
    """Check which local PipeWire/ALSA recording, STT, and TTS binaries exist."""
    c = cfg or VoiceConfig()
    return {
        "recorder": bool(shutil.which(c.recorder) or shutil.which("arecord")),
        "stt": bool(shutil.which(c.stt_bin)),
        "tts": bool(shutil.which(c.tts_bin)),
    }


def speak(text: str, *, cfg: VoiceConfig | None = None) -> bool:
    """Speak a short response via espeak-ng if installed; returns True if spoken."""
    c = cfg or VoiceConfig()
    if not shutil.which(c.tts_bin):
        return False
    subprocess.run([c.tts_bin, text[:240]], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return True


def run_voice_loop(
    transcript_source: Callable[[], str | None],
    on_command: Callable[[str], str],
    *,
    wake_word: str = "hey inator",
    tts: bool = False,
) -> int:
    """Process transcripts from a mic/STT source or stdin; Tier-2 consent still stays in shell."""
    processed = 0
    while True:
        raw = transcript_source()
        if raw is None:
            break
        cmd = strip_wake_word(raw, wake_word=wake_word)
        if cmd is None:
            continue
        reply = on_command(cmd)
        processed += 1
        if tts:
            speak(reply)
    return processed
