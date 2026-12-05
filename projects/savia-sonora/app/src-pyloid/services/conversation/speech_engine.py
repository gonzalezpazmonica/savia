"""Speech engine interface (SE-537 D3).

* `SpeechEngine` — what the worker needs: `load()` once, `synthesize(text)`.
* `KokoroEngine` — Kokoro loaded **only** from the local Hugging Face cache.
  It never downloads: if the weights, config or voice are missing it raises
  `ModelMissing` before importing Kokoro, and when present it hands Kokoro
  local file paths so `hf_hub_download` is never reached. Downloading the
  model is an explicit action of the person in settings (SE-537 S3).
* `DeterministicEngine` — test double: same text, same PCM, no I/O.

There is no cloud fallback anywhere in this module, by design.
"""

from __future__ import annotations

import importlib.util
import os
import sys
from pathlib import Path
from typing import Protocol

import numpy as np

NO_VOICE = "no tengo voz"
MODEL_MISSING = "falta el modelo de voz"

KOKORO_REPO = "hexgrad/Kokoro-82M"
KOKORO_WEIGHTS = "kokoro-v1_0.pth"


class SpeechUnavailable(Exception):
    reason = "engine-failed"
    message = NO_VOICE

    def payload(self) -> dict:
        return {"reason": self.reason, "message": self.message}


class EngineFailed(SpeechUnavailable):
    pass


class ModelMissing(SpeechUnavailable):
    reason = "model-missing"
    message = MODEL_MISSING


class SpeechEngine(Protocol):
    name: str
    sample_rate: int
    channels: int

    def load(self) -> None: ...

    def synthesize(self, text: str) -> np.ndarray: ...


class DeterministicEngine:
    """Test double. A sine whose length depends on the text; never touches I/O."""

    name = "deterministic"

    def __init__(self, sample_rate=24000, channels=1, ms_per_char=10, antiphase=False,
                 nan=False, fail_load=False, fail_on=None):
        self.sample_rate = sample_rate
        self.channels = channels
        self.ms_per_char = ms_per_char
        self.antiphase = antiphase
        self.nan = nan
        self.fail_load = fail_load
        self.fail_on = fail_on
        self.loads = 0

    def load(self) -> None:
        self.loads += 1
        if self.fail_load:
            raise EngineFailed("deterministic engine configured to fail")

    def synthesize(self, text: str) -> np.ndarray:
        if self.fail_on and self.fail_on in text:
            raise EngineFailed(f"deterministic engine fails on {self.fail_on!r}")
        n = max(1, int(len(text) * self.ms_per_char * self.sample_rate / 1000))
        t = np.arange(n, dtype=np.float32) / self.sample_rate
        mono = (0.5 * np.sin(2 * np.pi * 220.0 * t)).astype(np.float32)
        if self.nan:
            mono[::2] = np.nan
        if self.channels == 1:
            return mono
        right = -mono if self.antiphase else mono
        return np.stack([mono] + [right] * (self.channels - 1), axis=1)


def hf_cache_dir() -> Path:
    if os.environ.get("HF_HUB_CACHE"):
        return Path(os.environ["HF_HUB_CACHE"])
    if os.environ.get("HF_HOME"):
        return Path(os.environ["HF_HOME"]) / "hub"
    return Path.home() / ".cache" / "huggingface" / "hub"


def kokoro_snapshot(cache_dir=None, voice="ef_dora") -> Path | None:
    """The cached snapshot holding config, weights and `voice`, or None."""
    root = Path(cache_dir) if cache_dir is not None else hf_cache_dir()
    snapshots = root / ("models--" + KOKORO_REPO.replace("/", "--")) / "snapshots"
    if not snapshots.is_dir():
        return None
    for snap in sorted(snapshots.iterdir(), reverse=True):
        needed = (snap / "config.json", snap / KOKORO_WEIGHTS, snap / "voices" / f"{voice}.pt")
        if all(p.is_file() for p in needed):
            return snap
    return None


def kokoro_cached(cache_dir=None, voice="ef_dora") -> bool:
    return kokoro_snapshot(cache_dir, voice) is not None


def kokoro_installed() -> bool:
    """kokoro 0.9.4 needs Python < 3.13; pyproject installs it only there."""
    return importlib.util.find_spec("kokoro") is not None


class KokoroEngine:
    name = "kokoro"
    sample_rate = 24000
    channels = 1

    def __init__(self, voice="ef_dora", lang="e", speed=1.0, cache_dir=None):
        self.voice = voice
        self.lang = lang
        self.speed = speed
        self.cache_dir = cache_dir
        self._pipeline = None
        self._voice_path = None

    def load(self) -> None:
        # Before the cache: without the package, «falta el modelo de voz»
        # would send the person to download weights that can never be used.
        if not kokoro_installed():
            raise EngineFailed(
                "kokoro is not installed: kokoro 0.9.4 needs Python < 3.13, "
                f"this is Python {sys.version_info.major}.{sys.version_info.minor}"
            )
        snap = kokoro_snapshot(self.cache_dir, self.voice)
        if snap is None:
            raise ModelMissing(f"Kokoro weights or voice {self.voice} not in local cache")
        # Belt and braces: even if something inside Kokoro asks the hub, it
        # must answer from the cache or fail, never fetch.
        os.environ["HF_HUB_OFFLINE"] = "1"
        try:
            from kokoro import KModel, KPipeline  # type: ignore

            model = KModel(repo_id=KOKORO_REPO, config=str(snap / "config.json"),
                           model=str(snap / KOKORO_WEIGHTS)).eval()
            self._pipeline = KPipeline(lang_code=self.lang, repo_id=KOKORO_REPO, model=model)
        except Exception as exc:
            raise EngineFailed(f"Kokoro failed to load: {exc}") from exc
        self._voice_path = str(snap / "voices" / f"{self.voice}.pt")

    def synthesize(self, text: str) -> np.ndarray:
        if self._pipeline is None:
            raise EngineFailed("Kokoro not loaded")
        try:
            parts = []
            for result in self._pipeline(text, voice=self._voice_path, speed=self.speed):
                audio = result.audio
                if audio is None:
                    continue
                if hasattr(audio, "detach"):
                    audio = audio.detach().cpu().numpy()
                parts.append(np.asarray(audio, dtype=np.float32))
        except Exception as exc:
            raise EngineFailed(f"Kokoro failed to synthesise: {exc}") from exc
        if not parts:
            return np.zeros(0, dtype=np.float32)
        return np.concatenate(parts)


ENGINES = {"deterministic": DeterministicEngine, "kokoro": KokoroEngine}


def make_engine(name: str, **kwargs) -> SpeechEngine:
    try:
        return ENGINES[name](**kwargs)
    except KeyError:
        raise ValueError(f"unknown speech engine {name!r}") from None
