"""SE-537 S1+S2 / SE-538 S2 — integración de sesión, voz y atajos.

Sesión FALSA (tests/fixtures/fake_claude_stream.py) en un proceso real, voz
con `TtsCore` + `DeterministicEngine` (o Kokoro con la caché vacía) y un
sumidero falso. Nada descarga modelos ni toca la red ni el altavoz.

El controlador cablea:
* sesión → separador de frases → cola de voz (SpeechCoordinator);
* atajo de conversación pulsado mientras habla → interrupt_speech, sin
  cancelar la sesión;
* eventos de voz (speech-*) → UI por el mismo emisor que los de la sesión.
"""

import sys
import threading
import time
from pathlib import Path
from unittest.mock import Mock

import numpy as np
import pytest

from services.conversation.claude_session import ClaudeSession
from services.conversation.speech_engine import DeterministicEngine, KokoroEngine
from services.conversation.tts_worker import FakeClock, FakeSink, TtsCore
from services.dictation import DictationPipeline
from services.hotkey import HotkeyService
from services.settings import Settings

FAKE = Path(__file__).parent / "fixtures" / "fake_claude_stream.py"
AUDIO = np.ones(1600, dtype=np.float32)


def wait_for(cond, timeout=10.0):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if cond():
            return True
        time.sleep(0.01)
    return False


class FakeAudio:
    CHANNELS = 1
    SAMPLE_RATE = 16000

    def start_recording(self):
        pass

    def stop_recording(self):
        return AUDIO


@pytest.fixture
def db(tmp_path):
    from services.database import DatabaseService
    return DatabaseService(tmp_path / "test.db")


@pytest.fixture
def fake_log(tmp_path, monkeypatch):
    log = tmp_path / "fake.log"
    monkeypatch.setenv("FAKE_CLAUDE_LOG", str(log))
    return log


class Rig:
    """Controlador real con sesión falsa y voz determinista."""

    def __init__(self, db, tmp_path, transcript, engine=None):
        from app_controller import AppController

        self.timeline = []  # ("ui", name, payload) y ("say", texto) en orden
        self.lock = threading.Lock()
        settings_service = Mock(get_settings=lambda: Settings())
        self.transcription = Mock()
        self.transcription.transcribe.return_value = transcript
        self.clipboard = Mock()
        dictation = DictationPipeline(
            settings_service=settings_service,
            transcription_service=self.transcription,
            clipboard_service=self.clipboard,
            db=db,
            audio_service=Mock(CHANNELS=1, SAMPLE_RATE=16000),
            is_model_loaded=lambda: True,
            is_model_loading=lambda: False,
        )
        ctrl = AppController.__new__(AppController)
        ctrl.db = db
        ctrl.audio_service = FakeAudio()
        ctrl.hotkey_service = HotkeyService()
        ctrl.dictation = dictation
        ctrl.settings_service = settings_service
        ctrl._popup_enabled = True
        ctrl._on_recording_start = None
        ctrl._on_recording_stop = None
        ctrl._on_transcription_complete = None
        ctrl._on_error = None
        ctrl._run_in_background = lambda fn: fn()
        ctrl._conversation_event_emitter = self._ui

        self.clock = FakeClock()
        self.sink = FakeSink(self.clock)
        rig = self

        def factory(emit):
            core = TtsCore(engine or DeterministicEngine(ms_per_char=10), rig.sink, emit,
                           clock=rig.clock)
            original_say = core.say

            def say(epoch, text):
                with rig.lock:
                    rig.timeline.append(("say", text))
                return original_say(epoch, text)

            core.say = say
            core.load()
            rig.core = core
            return core

        self.core = None
        ctrl._speech_worker_factory = factory
        ws = tmp_path / "ws"
        ws.mkdir()
        self.session = ClaudeSession(workspace_dir=ws, emit=ctrl._on_session_event,
                                     command=[sys.executable, str(FAKE)])
        ctrl._conversation_session = self.session
        ctrl.hotkey_service.set_callbacks(on_activate=ctrl._handle_hotkey_activate,
                                          on_deactivate=ctrl._handle_hotkey_deactivate)
        ctrl.hotkey_service.set_conversation_callbacks(on_start=ctrl._handle_conversation_start,
                                                       on_end=ctrl._handle_conversation_end)
        ctrl.hotkey_service.configure(hold_hotkey="ctrl+win", hold_enabled=True,
                                      conversation_hotkey="alt+win", conversation_enabled=True)
        self.ctrl = ctrl

    def _ui(self, name, payload=None):
        with self.lock:
            self.timeline.append(("ui", name, payload or {}))

    def ui(self, name):
        with self.lock:
            return [e[2] for e in self.timeline if e[0] == "ui" and e[1] == name]

    def index(self, pred):
        with self.lock:
            for i, e in enumerate(self.timeline):
                if pred(e):
                    return i
        return None

    def press(self, keys):
        hk = self.ctrl.hotkey_service
        hk._pressed_keys = set(keys)
        hk._check_hotkey_combo_press()

    def release(self, keys):
        hk = self.ctrl.hotkey_service
        hk._release_key(keys[0])
        hk._pressed_keys = set()

    def talk(self, keys=("alt", "win")):
        self.press(keys)
        self.release(keys)

    def finished(self):
        return self.ui("turn-finished")

    def close(self):
        self.session.stop()


@pytest.fixture
def make_rig(db, tmp_path, fake_log):
    rigs = []

    def build(transcript="FRASES por favor", engine=None):
        rig = Rig(db, tmp_path, transcript, engine)
        rigs.append(rig)
        return rig

    yield build
    for rig in rigs:
        rig.close()


class TestFullTurn:
    def test_first_sentence_is_queued_before_turn_finished(self, make_rig):
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.finished())
        first_say = rig.index(lambda e: e == ("say", "Primera frase."))
        finished = rig.index(lambda e: e[0] == "ui" and e[1] == "turn-finished")
        assert first_say is not None, rig.timeline
        assert first_say < finished
        assert rig.core.pending == ["Primera frase.", "Segunda frase."]

    def test_session_text_still_reaches_the_ui(self, make_rig):
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.finished())
        deltas = "".join(p["text"] for p in rig.ui("text-delta"))
        assert deltas == "Primera frase. Segunda frase."

    def test_voice_plays_the_queued_sentences(self, make_rig):
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.finished())
        while rig.core.step():
            pass
        spoken = [p["text"] for p in rig.ui("speech-started")]
        assert spoken == ["Primera frase.", "Segunda frase."]


class TestInterruptWhileSpeaking:
    def test_conversation_hotkey_cuts_voice_and_turn_still_finishes(
        self, make_rig, tmp_path, monkeypatch
    ):
        gate = tmp_path / "gate"
        monkeypatch.setenv("FAKE_CLAUDE_GATE", str(gate))
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        assert rig.core.step()  # empieza a sonar la primera frase
        assert rig.ui("speech-started")
        pid = rig.session.pid

        rig.press(("alt", "win"))  # barge-in: pulsado mientras habla

        assert rig.ui("speech-interrupted")
        assert rig.core.pending == []
        gate.write_text("ok")
        assert wait_for(lambda: rig.finished())
        finished = rig.finished()[-1]
        assert finished["is_error"] is False
        assert "Segunda frase." in finished["text"]
        # La sesión sigue: mismo proceso, nada cancelado y la cola sigue vacía.
        assert rig.session.is_alive() and rig.session.pid == pid
        assert rig.core.pending == []
        assert rig.core.step() is False
        rig.release(("alt", "win"))

    def test_hotkey_when_silent_does_not_interrupt(self, make_rig):
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.finished())
        while rig.core.step():
            pass
        rig.press(("alt", "win"))
        assert rig.ui("speech-interrupted") == []
        rig.release(("alt", "win"))


class TestBrokenVoice:
    @pytest.mark.parametrize("engine_kind", ["kokoro-empty-cache", "synthesis-fails"])
    def test_text_comes_out_and_voice_does_not(self, make_rig, tmp_path, engine_kind):
        if engine_kind == "kokoro-empty-cache":
            empty = tmp_path / "hf-vacio"
            empty.mkdir()
            engine = KokoroEngine(cache_dir=empty)
        else:
            engine = DeterministicEngine(fail_on="frase")
        rig = make_rig(engine=engine)
        rig.talk()
        assert wait_for(lambda: rig.finished())
        while rig.core.step():
            pass
        assert "".join(p["text"] for p in rig.ui("text-delta")) == "Primera frase. Segunda frase."
        assert rig.finished()[-1]["is_error"] is False
        assert rig.ui("speech-unavailable")
        assert rig.ui("speech-started") == []
        assert rig.sink.blocks == []


class TestDictationNeverReachesSession:
    def test_dictation_sends_nothing(self, make_rig, fake_log):
        rig = make_rig(transcript="texto dictado")
        rig.talk(("ctrl", "win"))
        rig.clipboard.paste_at_cursor.assert_called_once_with("texto dictado")
        assert rig.session.pid is None  # ni siquiera arranca la sesión
        assert not fake_log.exists() or fake_log.read_text() == ""
        assert rig.ui("turn-started") == []
        assert rig.core is None or rig.core.pending == []

    def test_dictation_after_conversation_sends_nothing_more(self, make_rig, fake_log):
        rig = make_rig()
        rig.talk()
        assert wait_for(lambda: rig.finished())
        rig.talk(("ctrl", "win"))
        time.sleep(0.2)
        users = [line for line in fake_log.read_text().splitlines() if '"type": "user"' in line]
        assert len(users) == 1
        assert len(rig.ui("turn-started")) == 1


class TestMouthFollowsCurrentEpoch:
    def test_no_speech_level_of_an_interrupted_epoch(self, make_rig, tmp_path, monkeypatch):
        gate = tmp_path / "gate"
        monkeypatch.setenv("FAKE_CLAUDE_GATE", str(gate))
        # 40 ms por carácter: la primera frase dura 14 bloques y sigue sonando.
        rig = make_rig(engine=DeterministicEngine(ms_per_char=40))
        rig.talk()
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        for _ in range(4):
            rig.core.step()
        old_epoch = rig.core.epoch
        rig.core.publish_levels()
        assert [p["epoch"] for p in rig.ui("speech-level")] == [old_epoch]
        for _ in range(2):  # niveles medidos que aún no se han publicado
            rig.core.step()
        assert rig.ui("speech-finished") == []  # sigue hablando
        rig.press(("alt", "win"))
        cut = rig.index(lambda e: e[0] == "ui" and e[1] == "speech-interrupted")
        assert cut is not None
        rig.core.publish_levels()
        gate.write_text("ok")
        assert wait_for(lambda: rig.finished())
        while rig.core.step():
            rig.core.publish_levels()
        with rig.lock:
            after = [e[2] for e in rig.timeline[cut:] if e[0] == "ui" and e[1] == "speech-level"]
        assert all(p["epoch"] > old_epoch for p in after)
        rig.release(("alt", "win"))


class TestWorkIndicatorOnlySession:
    def test_speech_events_never_change_work_indicator(self):
        from services.conversation.tts_worker import WorkIndicator

        wi = WorkIndicator()
        wi.on_event("turn-started", {"turn_id": 1})
        wi.on_event("tool-running", {"turn_id": 1, "name": "Bash"})  # lo que emite la sesión
        assert wi.working and wi.tool == "Bash"
        for name in ("speech-started", "speech-finished", "speech-interrupted",
                     "speech-unavailable", "speech-level"):
            wi.on_event(name, {"epoch": 1})
            assert wi.working and wi.tool == "Bash"
        wi.on_event("turn-finished", {"turn_id": 1, "is_error": False})
        assert not wi.working
        wi.on_event("speech-started", {"epoch": 2})
        assert not wi.working


class TestWorkerDoesNotStart:
    def test_text_flows_when_the_voice_process_cannot_start(self, make_rig):
        rig = make_rig()

        def broken(emit):
            raise OSError("spawn failed")

        rig.ctrl._speech_worker_factory = broken
        rig.talk()
        assert wait_for(lambda: rig.finished())
        assert rig.finished()[-1]["is_error"] is False
        assert "".join(p["text"] for p in rig.ui("text-delta")) == "Primera frase. Segunda frase."
        assert rig.ui("speech-unavailable")[0]["message"] == "no tengo voz"
