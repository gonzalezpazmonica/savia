"""SE-537 S3 — cancelar el trabajo, red caída y egreso.

Todo con la sesión FALSA (tests/fixtures/fake_claude_stream.py), que anota
en FAKE_CLAUDE_LOG cada línea que recibe por stdin. Ni CLI real ni red.

- D4: «Parar trabajo» (request_cancel_execution) interrumpe el turno por stdin
  con un control_request interrupt, sin matar el proceso, y emite
  execution-cancel-requested y después execution-cancelled. Calla la voz por
  un gancho (S2 lo conecta).
- Una orden hablada no cancela nada: es texto para la sesión.
- D5: sin red, session-offline lleva la frase fija; no hay reintento en bucle.
- D7: a la sesión solo llega el texto del turno; ningún audio ni ruta de
  audio; ningún socket desde el proceso de Sonora.
"""

import base64
import socket
import sys
import time
from unittest.mock import Mock

import numpy as np
import pytest

from services.conversation.claude_session import OFFLINE_TEXT, ClaudeSession
from services.hotkey import HotkeyService
from services.settings import Settings
from tests.test_claude_session import FAKE, Recorder, read_log
from tests.test_conversation_arbitration import FakeAudio, make_dictation, press_and_release


@pytest.fixture
def db(tmp_path):
    from services.database import DatabaseService
    return DatabaseService(tmp_path / "test.db")


@pytest.fixture
def workspace(tmp_path):
    ws = tmp_path / "savia-workspace"
    ws.mkdir()
    return ws


@pytest.fixture
def fake_log(tmp_path, monkeypatch):
    log = tmp_path / "fake.log"
    monkeypatch.setenv("FAKE_CLAUDE_LOG", str(log))
    return log


def received(log):
    return [e["received"] for e in read_log(log) if "received" in e]


def user_texts(log):
    out = []
    for msg in received(log):
        if msg.get("type") == "user":
            out.append("".join(b.get("text", "") for b in msg["message"]["content"]))
    return out


def make_session(workspace, rec):
    return ClaudeSession(workspace_dir=workspace, emit=rec,
                         command=[sys.executable, str(FAKE)])


# ------------------------------------------------------------ sesión ----

class TestSessionInterrupt:
    def test_interrupt_cuts_the_turn_and_keeps_the_process(self, workspace, fake_log):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.send_turn("LARGO cuenta hasta 400")
            assert rec.wait_count("text-delta", 1)
            pid = s.pid
            assert s.interrupt() is True
            assert rec.wait_count("execution-cancelled", 1)
            assert s.is_alive() and s.pid == pid
            names = rec.names()
            assert names.index("execution-cancel-requested") < names.index("execution-cancelled")
            finished = rec.of("turn-finished")[0]
            assert finished["cancelled"] is True and finished["is_error"] is True
            # La sesión sigue: el turno siguiente va al mismo proceso.
            assert s.send_turn("Di vivo")
            assert rec.wait_count("turn-finished", 2)
            assert rec.of("turn-finished")[1]["is_error"] is False
            assert s.pid == pid and s.starts == 1
        finally:
            s.stop()
        interrupts = [m for m in received(fake_log) if m.get("type") == "control_request"]
        assert len(interrupts) == 1
        assert interrupts[0]["request"] == {"subtype": "interrupt"}
        assert interrupts[0]["request_id"]

    def test_interrupt_without_active_turn_does_nothing(self, workspace, fake_log):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.interrupt() is False
            assert "execution-cancel-requested" not in rec.names()
            assert s.pid is None  # no arranca un proceso para cancelar nada
        finally:
            s.stop()


class TestSessionOffline:
    def test_offline_carries_the_fixed_phrase_and_does_not_resend(self, workspace, fake_log):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("SINRED hola")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        offline = rec.of("session-offline")
        assert len(offline) == 1
        assert offline[0]["text"] == OFFLINE_TEXT
        assert OFFLINE_TEXT == "Ahora no puedo pensar: no hay conexión con mi sesión"
        # Sonora no reintenta: un solo mensaje enviado para un solo turno.
        assert user_texts(fake_log) == ["SINRED hola"]
        finished = rec.of("turn-finished")[0]
        assert finished["is_error"] is True
        assert "API Error" not in finished["text"]  # el error no se lee como respuesta

    def test_every_offline_event_has_the_fixed_phrase(self, workspace, monkeypatch):
        monkeypatch.setenv("FAKE_CLAUDE_EXIT_AT_START", "1")
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("hola")
            assert rec.wait_count("session-offline", 1)
        finally:
            s.stop()
        assert all(p.get("text") == OFFLINE_TEXT for p in rec.of("session-offline"))


# -------------------------------------------------------- controlador ----

def make_controller(db, workspace, transcript="texto dictado", audio=None):
    from app_controller import AppController
    dictation, transcription, clipboard = make_dictation(db, transcript)
    ctrl = AppController.__new__(AppController)
    ctrl.db = db
    ctrl.audio_service = FakeAudio()
    if audio is not None:
        ctrl.audio_service.stop_recording = lambda: audio
    ctrl.hotkey_service = HotkeyService()
    ctrl.dictation = dictation
    ctrl._popup_enabled = True
    ctrl._on_recording_start = None
    ctrl._on_recording_stop = None
    ctrl._on_transcription_complete = None
    ctrl._on_error = None
    ctrl._run_in_background = lambda fn: fn()
    ctrl.settings_service = Mock(get_settings=lambda: Settings())
    rec = Recorder()
    ctrl._conversation_event_emitter = rec
    ctrl._conversation_session = ClaudeSession(
        workspace_dir=workspace, emit=ctrl._emit_conversation,
        command=[sys.executable, str(FAKE)])
    ctrl.hotkey_service.set_callbacks(
        on_activate=ctrl._handle_hotkey_activate,
        on_deactivate=ctrl._handle_hotkey_deactivate,
    )
    ctrl.hotkey_service.set_conversation_callbacks(
        on_start=ctrl._handle_conversation_start,
        on_end=ctrl._handle_conversation_end,
    )
    ctrl.hotkey_service.configure(hold_hotkey="ctrl+win", hold_enabled=True,
                                  conversation_hotkey="alt+win",
                                  conversation_enabled=True)
    return ctrl, rec, clipboard, transcription


class TestCancelExecution:
    def test_stop_work_needs_confirmation(self, db, workspace, fake_log):
        ctrl, rec, _, _ = make_controller(db, workspace, transcript="LARGO cuenta")
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("text-delta", 1)
            result = ctrl.request_cancel_execution(confirmed=False)
            assert result["cancelled"] is False
            assert "execution-cancel-requested" not in rec.names()
            assert ctrl._conversation_session.interrupt() is True  # el turno seguía vivo
        finally:
            ctrl._drop_conversation_session()

    def test_confirmed_stop_interrupts_turn_and_silences_voice(self, db, workspace, fake_log):
        ctrl, rec, _, _ = make_controller(db, workspace, transcript="LARGO cuenta")
        silenced = []
        ctrl.set_speech_interrupter(lambda: silenced.append(True))
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("text-delta", 1)
            pid = ctrl._conversation_session.pid
            result = ctrl.request_cancel_execution(confirmed=True)
            assert result["cancelled"] is True
            assert rec.wait_count("execution-cancelled", 1)
            names = rec.names()
            assert names.index("execution-cancel-requested") < names.index("execution-cancelled")
            assert silenced == [True]
            assert ctrl._conversation_session.is_alive()
            assert ctrl._conversation_session.pid == pid
        finally:
            ctrl._drop_conversation_session()

    def test_stop_without_turn_does_not_fail(self, db, workspace, fake_log):
        ctrl, rec, _, _ = make_controller(db, workspace)
        try:
            result = ctrl.request_cancel_execution(confirmed=True)
            assert result["cancelled"] is False
            assert "execution-cancelled" not in rec.names()
        finally:
            ctrl._drop_conversation_session()

    def test_spoken_cancel_words_are_just_a_turn(self, db, workspace, fake_log):
        spoken = "borra… no, no borres"
        ctrl, rec, clipboard, _ = make_controller(db, workspace, transcript=spoken)
        silenced = []
        ctrl.set_speech_interrupter(lambda: silenced.append(True))
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("turn-finished", 1)
        finally:
            ctrl._drop_conversation_session()
        assert user_texts(fake_log) == [spoken]
        assert not [m for m in received(fake_log) if m.get("type") != "user"]
        assert "execution-cancel-requested" not in rec.names()
        assert "execution-cancelled" not in rec.names()
        assert silenced == []
        clipboard.paste_at_cursor.assert_not_called()


class TestOfflineController:
    def test_dictation_still_works_when_the_session_is_offline(self, db, workspace, fake_log):
        ctrl, rec, clipboard, transcription = make_controller(db, workspace)
        transcription.transcribe.return_value = "SINRED hola"
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("turn-finished", 1)
            assert rec.of("session-offline")[0]["text"] == OFFLINE_TEXT
            transcription.transcribe.return_value = "dictado sin red"
            press_and_release(ctrl.hotkey_service, ["ctrl", "win"])
            clipboard.paste_at_cursor.assert_called_once_with("dictado sin red")
        finally:
            ctrl._drop_conversation_session()
        assert user_texts(fake_log) == ["SINRED hola"]

    def test_controller_offline_without_session_has_fixed_phrase(self, db, workspace):
        ctrl, rec, _, _ = make_controller(db, workspace)
        ctrl._conversation_session = None
        ctrl._conversation_session_error = "workspace no configurado"
        press_and_release(ctrl.hotkey_service, ["alt", "win"])
        assert rec.of("session-offline")[0]["text"] == OFFLINE_TEXT


# ------------------------------------------------------------- egreso ----

SOCKET_GUARD = '''
import os, socket

_log = os.environ["EGRESS_GUARD_LOG"]

def _blocked(*a, **k):
    with open(_log, "a") as f:
        f.write("%d socket\\n" % os.getpid())
    raise OSError("red bloqueada en el hijo")

for _name in ("connect", "connect_ex", "sendto", "sendmsg", "bind"):
    setattr(socket.socket, _name, _blocked)
socket.create_connection = _blocked
'''


@pytest.fixture
def child_socket_guard(tmp_path, monkeypatch):
    """Bloquea sockets en cualquier proceso hijo de Python (sesión, worker spawn)."""
    guard_dir = tmp_path / "guard"
    guard_dir.mkdir()
    (guard_dir / "sitecustomize.py").write_text(SOCKET_GUARD)
    log = tmp_path / "egress-guard.log"
    monkeypatch.setenv("EGRESS_GUARD_LOG", str(log))
    monkeypatch.setenv("PYTHONPATH", str(guard_dir))
    return log


def _child_probe(q):
    import socket as s
    try:
        s.socket().connect(("127.0.0.1", 9))
    except OSError:
        pass
    q.put("done")


_BANNED_NET = {"socket", "urllib", "http", "requests", "httpx", "aiohttp", "websocket",
               "websockets", "ssl", "ftplib", "smtplib"}
_NET_BINARIES = {"curl", "wget", "nc", "ncat", "ssh", "scp", "ftp"}


def _network_offenders(source):
    import ast
    found = []
    for node in ast.walk(ast.parse(source)):
        if isinstance(node, ast.Import):
            found += [a.name for a in node.names if a.name.split(".")[0] in _BANNED_NET]
        elif isinstance(node, ast.ImportFrom) and node.module:
            if node.module.split(".")[0] in _BANNED_NET:
                found.append(node.module)
        elif isinstance(node, ast.Call):
            fn = node.func
            name = fn.id if isinstance(fn, ast.Name) else getattr(fn, "attr", "")
            if name in ("__import__", "import_module"):
                found.append(name)
            elif name in ("run", "Popen", "call", "check_call", "check_output", "system"):
                consts = [c.value for c in ast.walk(node)
                          if isinstance(c, ast.Constant) and isinstance(c.value, str)]
                found += [c for c in consts if c in _NET_BINARIES]
    return found


def _mutated_worker_main(epoch_value, cmd_q, evt_q):
    """Worker real con un motor mutado que abre un socket al sintetizar."""
    import socket as s
    from services.conversation import speech_engine, tts_worker

    class NetEngine(speech_engine.DeterministicEngine):
        def synthesize(self, text):
            try:
                s.socket().connect(("127.0.0.1", 9))
            except OSError:
                pass
            return super().synthesize(text)

    speech_engine.ENGINES["net"] = NetEngine
    tts_worker._child_main("net", {}, "null", {}, epoch_value, cmd_q, evt_q)


class TestChildProcessEgress:
    def test_guard_catches_a_socket_in_a_spawned_child(self, child_socket_guard):
        # Autocomprobación del instrumento: un hijo spawn que abre un socket queda anotado.
        import multiprocessing as mp
        ctx = mp.get_context("spawn")
        q = ctx.Queue()
        p = ctx.Process(target=_child_probe, args=(q,))
        p.start()
        assert q.get(timeout=60) == "done"
        p.join(10)
        assert "socket" in child_socket_guard.read_text()

    def test_guard_catches_a_socket_in_the_voice_worker_loop(self, child_socket_guard):
        # Autocomprobación con el worker mutado: el bucle real (_child_main) sintetiza
        # con un motor que abre un socket; el guardián tiene que anotarlo.
        import multiprocessing as mp
        ctx = mp.get_context("spawn")
        cmd_q, evt_q = ctx.Queue(), ctx.Queue()
        epoch = ctx.Value("q", 0)
        p = ctx.Process(target=_mutated_worker_main, args=(epoch, cmd_q, evt_q), daemon=True)
        p.start()
        try:
            cmd_q.put(("say", 0, 0, "Una frase."))
            deadline = time.monotonic() + 60
            while time.monotonic() < deadline and not (
                    child_socket_guard.exists() and child_socket_guard.read_text()):
                time.sleep(0.05)
        finally:
            cmd_q.put(("stop",))
            p.join(10)
            if p.is_alive():
                p.terminate()
        assert "socket" in child_socket_guard.read_text()

    def test_voice_worker_opens_no_socket(self, child_socket_guard):
        # El worker real (TtsWorkerProcess, spawn) habla una frase bajo el guardián.
        from services.conversation.tts_worker import TtsWorkerProcess
        rec = Recorder()
        worker = TtsWorkerProcess(rec, engine="deterministic",
                                  engine_kwargs={"ms_per_char": 1}, sink="null")
        worker.start()
        try:
            assert rec.wait_count("speech-ready", 1, timeout=60)
            epoch = worker.begin_epoch()
            assert worker.say(epoch, "Hola, soy Savia.")
            assert rec.wait_count("speech-finished", 1, timeout=60)
        finally:
            worker.stop()
        assert not child_socket_guard.exists() or child_socket_guard.read_text() == ""

    def test_session_child_opens_no_socket(
        self, db, workspace, fake_log, child_socket_guard
    ):
        ctrl, rec, _, _ = make_controller(
            db, workspace, transcript="hola", audio=np.zeros(16000, np.float32))
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("turn-finished", 1)
        finally:
            ctrl._drop_conversation_session()
        assert not child_socket_guard.exists() or child_socket_guard.read_text() == ""

    @pytest.mark.parametrize("source", [
        "import socket",
        "from urllib import request",
        "__import__('soc' + 'ket')",
        "import importlib\nimportlib.import_module('socket')",
        "import subprocess\nsubprocess.run(['curl', 'x'])",
    ])
    def test_drift_alarm_flags_direct_dynamic_and_subprocess_network(self, source):
        assert _network_offenders(source) != []

    def test_drift_alarm_conversation_modules_have_no_network_hooks(self):
        # Alarma de deriva sobre imports directos y dinámicos de services/conversation/.
        # NO prueba «sin red en el worker»: eso lo miden los tests con guardián de arriba.
        import pathlib
        import services.conversation as pkg
        offenders = []
        for path in pathlib.Path(pkg.__file__).parent.glob("*.py"):
            offenders += [f"{path.name}:{n}" for n in _network_offenders(path.read_text())]
        assert offenders == []


class TestEgress:
    def test_only_turn_text_reaches_the_session_and_no_socket_is_used(
        self, db, workspace, fake_log, monkeypatch, tmp_path
    ):
        sockets = []

        def blocked(*args, **kwargs):
            sockets.append(args)
            raise OSError("red bloqueada en el test de egreso")

        # Red bloqueada en el proceso de Sonora: cualquier socket falla y queda anotado.
        monkeypatch.setattr(socket, "socket", blocked)
        monkeypatch.setattr(socket, "create_connection", blocked)

        rng = np.random.default_rng(537)
        audio = rng.standard_normal(16000).astype(np.float32)  # 1 s, inconfundible
        audio_b64 = base64.b64encode(audio.tobytes()).decode()
        audio_path = tmp_path / "turno.wav"
        audio_path.write_bytes(audio.tobytes())

        ctrl, rec, _, transcription = make_controller(
            db, workspace, transcript="qué tengo hoy", audio=audio)
        try:
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("turn-finished", 1)
            transcription.transcribe.return_value = "y mañana"
            press_and_release(ctrl.hotkey_service, ["alt", "win"])
            assert rec.wait_count("turn-finished", 2)
            # Tras la conversación, el dictado no envía nada.
            transcription.transcribe.return_value = "solo pegar"
            press_and_release(ctrl.hotkey_service, ["ctrl", "win"])
        finally:
            ctrl._drop_conversation_session()

        assert sockets == []
        msgs = received(fake_log)
        assert user_texts(fake_log) == ["qué tengo hoy", "y mañana"]
        for msg in msgs:
            assert set(msg) == {"type", "message"}
            assert msg["message"]["role"] == "user"
            for block in msg["message"]["content"]:
                assert set(block) == {"type", "text"} and block["type"] == "text"
        raw = fake_log.read_text()
        assert audio_b64[:64] not in raw
        assert str(audio_path) not in raw
        for marker in (".wav", ".mp3", ".ogg", ".flac", ".pcm", "audio"):
            assert marker not in raw.lower()
        argv = [e["argv"] for e in read_log(fake_log) if "argv" in e]
        assert argv and all(not any(".wav" in a for a in av) for av in argv)
