"""SE-537 S2/S3 — speech engine behind an interface; Kokoro only from cache.

Cold cache: nothing is downloaded and no socket is opened; the worker says
«falta el modelo de voz». Real Kokoro is opt-in and only when cached.
"""

import os
import socket

import numpy as np
import pytest

from services.conversation.speech_engine import (
    DeterministicEngine,
    EngineFailed,
    KokoroEngine,
    ModelMissing,
    kokoro_cached,
    make_engine,
)
from services.conversation.tts_worker import FakeClock, FakeSink, TtsCore


class Recorder:
    def __init__(self):
        self.events = []

    def __call__(self, name, payload=None):
        self.events.append((name, payload))

    def of(self, name):
        return [p for n, p in self.events if n == name]


@pytest.fixture
def no_network(monkeypatch):
    calls = []

    def deny(*args, **kwargs):
        calls.append(args)
        raise OSError("network blocked by test")

    monkeypatch.setattr(socket.socket, "connect", deny)
    monkeypatch.setattr(socket.socket, "connect_ex", deny)
    monkeypatch.setattr(socket, "create_connection", deny)
    monkeypatch.setattr(socket, "getaddrinfo", deny)
    return calls


def test_deterministic_engine_is_deterministic_and_shaped():
    a = DeterministicEngine().synthesize("Hola.")
    b = DeterministicEngine().synthesize("Hola.")
    assert np.array_equal(a, b) and a.ndim == 1
    stereo = DeterministicEngine(channels=2, antiphase=True).synthesize("Hola.")
    assert stereo.shape[1] == 2
    assert np.allclose(stereo[:, 0], -stereo[:, 1])


def test_deterministic_engine_failures():
    with pytest.raises(EngineFailed):
        DeterministicEngine(fail_load=True).load()
    with pytest.raises(EngineFailed):
        DeterministicEngine(fail_on="x").synthesize("xx")


def test_make_engine_rejects_unknown_names():
    assert make_engine("deterministic").name == "deterministic"
    with pytest.raises(ValueError):
        make_engine("edge-tts")  # no cloud engine exists to pick


def test_kokoro_synthesize_without_load_fails_closed():
    with pytest.raises(EngineFailed):
        KokoroEngine().synthesize("Hola.")

def test_cold_cache_does_not_download_and_reports_missing_model(tmp_path, no_network, monkeypatch):
    monkeypatch.delenv("HF_HUB_OFFLINE", raising=False)
    assert kokoro_cached(tmp_path) is False
    engine = KokoroEngine(cache_dir=tmp_path)
    with pytest.raises(ModelMissing) as exc:
        engine.load()
    assert exc.value.message == "falta el modelo de voz"
    assert list(tmp_path.iterdir()) == []  # nothing written to the cache
    assert no_network == []

    rec = Recorder()
    clock = FakeClock()
    core = TtsCore(KokoroEngine(cache_dir=tmp_path), FakeSink(clock), rec, clock=clock)
    core.load()
    assert rec.of("speech-unavailable") == [
        {"reason": "model-missing", "message": "falta el modelo de voz"}
    ]
    assert no_network == []


def test_kokoro_cached_requires_weights_config_and_voice(tmp_path):
    snap = tmp_path / "models--hexgrad--Kokoro-82M" / "snapshots" / "abc"
    (snap / "voices").mkdir(parents=True)
    (snap / "config.json").write_text("{}")
    (snap / "kokoro-v1_0.pth").write_bytes(b"x")
    assert kokoro_cached(tmp_path, voice="ef_dora") is False
    (snap / "voices" / "ef_dora.pt").write_bytes(b"x")
    assert kokoro_cached(tmp_path, voice="ef_dora") is True


# ------------------------------------------------- real Kokoro (opt-in)


@pytest.mark.skipif(
    os.environ.get("VOICEFLOW_KOKORO_TESTS") != "1" or not kokoro_cached(),
    reason="real Kokoro only when VOICEFLOW_KOKORO_TESTS=1 and weights already cached",
)
def test_real_kokoro_from_cache_without_network(no_network):
    engine = KokoroEngine()
    engine.load()
    pcm = engine.synthesize("Hola, soy Savia.")
    assert pcm.size > 0 and np.all(np.isfinite(pcm))
    assert no_network == []
