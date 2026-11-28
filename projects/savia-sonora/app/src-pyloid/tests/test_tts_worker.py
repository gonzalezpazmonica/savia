"""SE-537 S2 (D3, D4) and SE-538 S2 — speech worker with queue and epoch.

The core (`TtsCore`) is synchronous and driven step by step with a fake
clock and a fake sink, so ordering is deterministic. `TtsWorkerProcess`
runs the same core in a child process; its tests use the deterministic
engine double and a null sink. Real Kokoro is only exercised by an opt-in
test and only when its weights are already in the local cache.
"""

import os
import socket
import time

import numpy as np
import pytest

from services.conversation.speech_engine import (
    DeterministicEngine,
    KokoroEngine,
    ModelMissing,
    kokoro_cached,
)
from services.conversation.tts_worker import (
    FakeClock,
    FakeSink,
    SpeechCoordinator,
    TtsCore,
    TtsWorkerProcess,
    WorkIndicator,
)


class Recorder:
    def __init__(self):
        self.events = []

    def __call__(self, name, payload=None):
        self.events.append((name, payload))

    def names(self):
        return [n for n, _ in self.events]

    def of(self, name):
        return [p for n, p in self.events if n == name]


def make_core(engine=None, gain=1.0, channels=1):
    clock = FakeClock()
    rec = Recorder()
    engine = engine or DeterministicEngine(channels=channels)
    sink = FakeSink(clock, gain=gain)
    core = TtsCore(engine, sink, rec, clock=clock)
    core.load()
    return core, sink, rec, clock


def run_until_idle(core, limit=10_000):
    for _ in range(limit):
        if not core.step():
            return
    raise AssertionError("core never went idle")


# ---------------------------------------------------------------- core


def test_engine_is_loaded_once_for_many_sentences():
    engine = DeterministicEngine()
    core, _, rec, _ = make_core(engine)
    epoch = core.begin_epoch()
    for text in ("Uno.", "Dos.", "Tres."):
        core.say(epoch, text)
    run_until_idle(core)
    assert engine.loads == 1
    assert [p["text"] for p in rec.of("speech-started")] == ["Uno.", "Dos.", "Tres."]
    assert rec.of("speech-ready") == [{"engine": "deterministic"}]


def test_interrupt_empties_queue_raises_epoch_and_cuts_playback():
    core, sink, rec, _ = make_core()
    epoch = core.begin_epoch()
    for text in ("Primera frase larga de prueba.", "Segunda.", "Tercera."):
        core.say(epoch, text)
    core.step()  # synthesise + start sentence 1
    core.step()  # one block sounds
    blocks_before = len(sink.blocks)
    new_epoch = core.interrupt_speech()
    assert new_epoch == epoch + 1
    assert core.epoch == new_epoch
    assert core.pending == []
    assert sink.aborts == 1
    run_until_idle(core)
    assert len(sink.blocks) == blocks_before  # nothing else sounded
    assert rec.of("speech-interrupted") == [{"epoch": new_epoch, "previous_epoch": epoch}]
    assert [p["text"] for p in rec.of("speech-started")] == ["Primera frase larga de prueba."]


def test_sentences_of_old_epoch_arriving_late_are_discarded():
    core, sink, rec, _ = make_core()
    old = core.begin_epoch()
    core.say(old, "Antes.")
    core.interrupt_speech()
    assert core.say(old, "Llega tarde.") is False
    run_until_idle(core)
    assert sink.blocks == []
    assert rec.of("speech-started") == []


def test_speech_level_is_published_outside_the_audio_path_with_epoch_and_seq():
    core, _, rec, clock = make_core()
    epoch = core.begin_epoch()
    core.say(epoch, "Hola.")
    core.step()
    core.step()
    assert rec.of("speech-level") == []  # nothing published from the write path
    core.publish_levels()
    (level,) = rec.of("speech-level")
    assert set(level) == {"epoch", "seq", "rms", "t"}
    assert level["epoch"] == epoch and level["seq"] == 0
    assert level["rms"] > 0
    assert level["t"] == pytest.approx(clock.now())


def test_speech_level_after_interrupt_is_never_published_for_old_epoch():
    core, _, rec, _ = make_core()
    epoch = core.begin_epoch()
    core.say(epoch, "Hola, buenos días.")
    core.step()
    core.step()
    core.interrupt_speech()
    core.publish_levels()
    assert all(p["epoch"] > epoch for p in rec.of("speech-level"))


def test_stereo_antiphase_engine_gives_nonzero_level():
    core, _, rec, _ = make_core(DeterministicEngine(channels=2, antiphase=True))
    epoch = core.begin_epoch()
    core.say(epoch, "Estéreo.")
    core.step()
    core.step()
    core.publish_levels()
    assert rec.of("speech-level")[0]["rms"] > 0.1


def test_nan_pcm_from_engine_yields_level_zero_not_nan():
    core, _, rec, _ = make_core(DeterministicEngine(nan=True))
    epoch = core.begin_epoch()
    core.say(epoch, "Ruido.")
    core.step()
    core.step()
    core.publish_levels()
    level = rec.of("speech-level")[0]["rms"]
    assert level == 0.0


def test_level_reflects_gain_applied_before_the_device():
    loud, _, rec_loud, _ = make_core(gain=1.0)
    quiet, _, rec_quiet, _ = make_core(gain=0.25)
    for core in (loud, quiet):
        e = core.begin_epoch()
        core.say(e, "Igual.")
        core.step()
        core.step()
        core.publish_levels()
    a = rec_loud.of("speech-level")[0]["rms"]
    b = rec_quiet.of("speech-level")[0]["rms"]
    assert b == pytest.approx(a / 4, rel=1e-5)


# ------------------------------------------------- broken engine, no network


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


def test_broken_engine_says_no_voice_as_text_and_makes_no_network_call(no_network):
    rec = Recorder()
    clock = FakeClock()
    sink = FakeSink(clock)
    core = TtsCore(DeterministicEngine(fail_load=True), sink, rec, clock=clock)
    core.load()
    coord = SpeechCoordinator(core, rec)
    coord.on_session_event("turn-started", {})
    coord.on_session_event("text-delta", {"text": "Las PR de hoy van bien. "})
    coord.on_session_event("text-delta", {"text": "Hay dos abiertas."})
    coord.on_session_event("turn-finished", {})
    run_until_idle(core)
    assert rec.of("speech-unavailable") == [
        {"reason": "engine-failed", "message": "no tengo voz"}
    ]
    assert sink.blocks == []
    assert coord.turn_text == "Las PR de hoy van bien. Hay dos abiertas."
    assert no_network == []


def test_engine_failing_mid_turn_reports_once_and_no_network(no_network):
    core, sink, rec, _ = make_core(DeterministicEngine(fail_on="explota"))
    epoch = core.begin_epoch()
    core.say(epoch, "Esto explota.")
    core.say(epoch, "Y esto también explota.")
    run_until_idle(core)
    assert rec.of("speech-unavailable") == [
        {"reason": "engine-failed", "message": "no tengo voz"}
    ]
    assert sink.blocks == []
    assert no_network == []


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


# ------------------------------------------------- coordinator (D3, D4)


class FakeSession:
    """Session double: records whether anyone tried to cancel its turn."""

    def __init__(self):
        self.cancelled = False

    def cancel(self):
        self.cancelled = True


def test_first_sentence_is_queued_before_turn_finished():
    core, _, rec, clock = make_core()
    coord = SpeechCoordinator(core, rec, clock=clock)
    coord.on_session_event("turn-started", {})
    clock.advance(1.0)
    coord.on_session_event("text-delta", {"text": "Hola, soy Savia. Ahora "})
    queued_at = clock.now()
    assert core.pending == ["Hola, soy Savia."]
    core.step()  # starts sounding while the turn is still running
    assert rec.of("speech-started")[0]["text"] == "Hola, soy Savia."
    clock.advance(4.0)
    coord.on_session_event("text-delta", {"text": "miro las PR"})
    assert core.pending == []  # an unfinished sentence is never spoken early
    started_before_finish = len(rec.of("speech-started"))
    coord.on_session_event("turn-finished", {})
    finished_at = clock.now()
    assert queued_at < finished_at
    assert started_before_finish == 1
    assert core.pending == ["Ahora miro las PR"]


def test_interrupt_speech_does_not_cancel_the_turn():
    core, sink, rec, clock = make_core()
    session = FakeSession()
    indicator = WorkIndicator()
    coord = SpeechCoordinator(core, rec, clock=clock)

    def session_event(name, payload):
        indicator.on_event(name, payload)
        coord.on_session_event(name, payload)

    session_event("turn-started", {})
    session_event("text-delta", {"text": "Voy por partes. Primero las PR. "})
    core.step()
    core.step()
    coord.interrupt_speech()
    assert indicator.working is True  # silencing the voice is not stopping work
    session_event("tool-running", {"tool": "Bash"})
    assert indicator.tool == "Bash"
    session_event("text-delta", {"text": "Después los tests."})
    session_event("turn-finished", {})
    run_until_idle(core)
    assert session.cancelled is False
    assert indicator.working is False
    assert coord.turn_text == "Voy por partes. Primero las PR. Después los tests."
    # Nothing of the interrupted turn sounded after the interrupt.
    assert [p["text"] for p in rec.of("speech-started")] == ["Voy por partes."]
    assert "execution-cancel-requested" not in rec.names()


def test_new_turn_gets_new_epoch_and_speaks_again_after_interrupt():
    core, _, rec, clock = make_core()
    coord = SpeechCoordinator(core, rec, clock=clock)
    coord.on_session_event("turn-started", {})
    coord.on_session_event("text-delta", {"text": "Uno. "})
    coord.interrupt_speech()
    coord.on_session_event("turn-finished", {})
    coord.on_session_event("turn-started", {})
    coord.on_session_event("text-delta", {"text": "Dos."})
    coord.on_session_event("turn-finished", {})
    run_until_idle(core)
    started = rec.of("speech-started")
    assert [p["text"] for p in started] == ["Dos."]
    assert started[0]["epoch"] == core.epoch


def test_work_indicator_ignores_speech_events():
    indicator = WorkIndicator()
    indicator.on_event("turn-started", {})
    for name in ("speech-interrupted", "speech-finished", "speech-unavailable", "speech-level"):
        indicator.on_event(name, {})
    assert indicator.working is True
    indicator.on_event("turn-finished", {})
    assert indicator.working is False and indicator.tool is None


# ------------------------------------------------- child process


def _wait(pred, timeout=20.0):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if pred():
            return True
        time.sleep(0.01)
    return pred()


def test_worker_process_loads_once_speaks_and_interrupts():
    rec = Recorder()
    worker = TtsWorkerProcess(
        rec,
        engine="deterministic",
        engine_kwargs={"ms_per_char": 40},
        sink="null",
        sink_kwargs={"realtime": True},
    )
    worker.start()
    try:
        assert _wait(lambda: rec.of("speech-ready"))
        epoch = worker.begin_epoch()
        worker.say(epoch, "Una frase bastante larga para que dure un rato sonando.")
        worker.say(epoch, "Otra que no debe sonar.")
        assert _wait(lambda: rec.of("speech-started"))
        new_epoch = worker.interrupt_speech()
        assert rec.of("speech-interrupted") == [{"epoch": new_epoch, "previous_epoch": epoch}]
        assert worker.say(epoch, "Tardía.") is False
        worker.say(new_epoch, "Nueva.")
        assert _wait(lambda: any(p["text"] == "Nueva." for p in rec.of("speech-started")))
        texts = [p["text"] for p in rec.of("speech-started")]
        assert "Otra que no debe sonar." not in texts and "Tardía." not in texts
        assert _wait(lambda: rec.of("speech-level"))
        assert all(np.isfinite(p["rms"]) for p in rec.of("speech-level"))
    finally:
        worker.stop()
    assert rec.of("speech-ready") == [{"engine": "deterministic"}]
    assert not worker.alive


def test_worker_process_with_broken_engine_reports_no_voice():
    rec = Recorder()
    worker = TtsWorkerProcess(rec, engine="deterministic", engine_kwargs={"fail_load": True}, sink="null")
    worker.start()
    try:
        assert _wait(lambda: rec.of("speech-unavailable"))
    finally:
        worker.stop()
    assert rec.of("speech-unavailable") == [{"reason": "engine-failed", "message": "no tengo voz"}]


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
