"""SE-537 S1 — sesión persistente de Claude en stream-json.

Todos estos tests usan una sesión FALSA (tests/fixtures/fake_claude_stream.py),
un ejecutable que habla stream-json. Ninguno lanza la CLI real de Claude ni
sale a la red. El arranque contra la CLI real en el Mac sigue pendiente.
"""

import json
import sys
import threading
import time
from pathlib import Path

import pytest

from services.conversation.claude_session import (
    PERMISSION_TEXT,
    ClaudeSession,
    build_claude_command,
)

FAKE = Path(__file__).parent / "fixtures" / "fake_claude_stream.py"


class Recorder:
    def __init__(self):
        self.events = []
        self._cond = threading.Condition()

    def __call__(self, name, payload=None):
        with self._cond:
            self.events.append((name, payload or {}))
            self._cond.notify_all()

    def names(self):
        return [n for n, _ in self.events]

    def of(self, name):
        return [p for n, p in self.events if n == name]

    def wait_for(self, predicate, timeout=10.0):
        deadline = time.monotonic() + timeout
        with self._cond:
            while not predicate():
                left = deadline - time.monotonic()
                if left <= 0:
                    return False
                self._cond.wait(left)
            return True

    def wait_count(self, name, n, timeout=10.0):
        return self.wait_for(lambda: len(self.of(name)) >= n, timeout)


def read_log(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]


@pytest.fixture
def workspace(tmp_path):
    ws = tmp_path / "savia-workspace"
    ws.mkdir()
    return ws


@pytest.fixture
def fake_env(tmp_path, monkeypatch):
    log = tmp_path / "fake.log"
    monkeypatch.setenv("FAKE_CLAUDE_LOG", str(log))
    return log


def make_session(workspace, rec, **kw):
    return ClaudeSession(
        workspace_dir=workspace,
        emit=rec,
        command=[sys.executable, str(FAKE)],
        **kw,
    )


class TestWorkspaceIsConfigured:
    def test_without_workspace_dir_it_refuses(self):
        with pytest.raises(ValueError):
            ClaudeSession(workspace_dir=None, emit=Recorder())
        with pytest.raises(ValueError):
            ClaudeSession(workspace_dir="", emit=Recorder())

    def test_missing_workspace_dir_is_refused_not_guessed(self, tmp_path):
        with pytest.raises(ValueError):
            ClaudeSession(workspace_dir=tmp_path / "no-existe", emit=Recorder())

    def test_process_runs_in_the_configured_workspace(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.send_turn("hola")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        starts = [e for e in read_log(fake_env) if "cwd" in e]
        assert starts and Path(starts[0]["cwd"]).resolve() == workspace.resolve()


class TestCommand:
    def test_default_command_is_persistent_stream_json(self):
        cmd = build_claude_command("claude")
        assert cmd[0] == "claude"
        assert "-p" in cmd
        assert cmd[cmd.index("--input-format") + 1] == "stream-json"
        assert cmd[cmd.index("--output-format") + 1] == "stream-json"
        assert "--include-partial-messages" in cmd

    def test_default_command_uses_manual_permissions_without_prompts(self):
        # Medición S0: «default» no es un modo válido en 2.1.330; manual +
        # --permission-prompts none rechaza al momento y nunca se cuelga.
        cmd = build_claude_command("claude")
        assert cmd[cmd.index("--permission-mode") + 1] == "manual"
        assert cmd[cmd.index("--permission-prompts") + 1] == "none"
        assert "--verbose" in cmd  # stream-json lo exige con -p

    def test_default_command_never_skips_permissions(self):
        cmd = " ".join(build_claude_command("claude"))
        assert "dangerously" not in cmd
        assert "bypassPermissions" not in cmd
        assert "acceptEdits" not in cmd
        assert "--allowedTools" not in cmd

    def test_resume_keeps_identity(self):
        cmd = build_claude_command("claude", resume_session_id="abc")
        assert cmd[cmd.index("--resume") + 1] == "abc"


class TestTurns:
    def test_turn_streams_text_in_parts_before_finishing(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.send_turn("¿cómo van las PR de hoy?")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        names = rec.names()
        assert names.index("turn-started") < names.index("text-delta")
        deltas = rec.of("text-delta")
        assert len(deltas) >= 2, "la respuesta debe llegar por partes"
        last_delta = max(i for i, n in enumerate(names) if n == "text-delta")
        assert last_delta < names.index("turn-finished")
        full = rec.of("turn-finished")[0]["text"]
        assert "".join(d["text"] for d in deltas) == full
        assert rec.of("turn-finished")[0]["is_error"] is False
        turn_id = rec.of("turn-started")[0]["turn_id"]
        assert all(d["turn_id"] == turn_id for d in deltas)

    def test_turn_text_reaches_the_session_as_user_message(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("¿cómo van las PR de hoy?")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        received = [e["received"] for e in read_log(fake_env) if "received" in e]
        assert received == [{
            "type": "user",
            "message": {"role": "user", "content": [
                {"type": "text", "text": "¿cómo van las PR de hoy?"}]},
        }]

    def test_two_turns_use_the_same_process(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.send_turn("primero")
            assert rec.wait_count("turn-finished", 1)
            pid1 = s.pid
            assert s.send_turn("segundo")
            assert rec.wait_count("turn-finished", 2)
            pid2 = s.pid
        finally:
            s.stop()
        assert pid1 is not None and pid1 == pid2
        pids = {e["pid"] for e in read_log(fake_env) if "received" in e}
        assert len(pids) == 1
        starts = [e for e in read_log(fake_env) if "argv" in e]
        assert len(starts) == 1
        assert rec.of("turn-finished")[1]["text"].startswith("Turno 2")

    def test_empty_text_is_not_sent(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            assert s.send_turn("   ") is False
        finally:
            s.stop()
        assert rec.of("turn-started") == []
        assert not [e for e in read_log(fake_env) if "received" in e]


class TestPermissions:
    def test_permission_denial_is_shown_as_text_and_not_approved(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("mira las PR, PERMISO")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        needed = rec.of("permission-needed")
        assert needed, "una petición de permiso debe verse en Sonora"
        assert needed[0]["text"] == PERMISSION_TEXT
        assert "necesito tu permiso en la terminal" in PERMISSION_TEXT.lower()
        assert needed[0]["tool"] == "Bash"
        # Sonora no escribió nada más que el turno: ninguna aprobación.
        received = [e["received"] for e in read_log(fake_env) if "received" in e]
        assert len(received) == 1 and received[0]["type"] == "user"
        # La herramienta en curso se anuncia por evento real, no por relleno.
        assert rec.of("tool-running")[0]["name"] == "Bash"

    def test_one_denial_shows_one_notice(self, workspace, fake_env):
        # La misma denegación llega por system/permission_denied, tool_result
        # y result.permission_denials: un solo aviso.
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("PERMISO")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        assert len(rec.of("permission-needed")) == 1

    def test_control_request_is_denied_never_allowed(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("CONTROL")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        replies = [e["control_reply"] for e in read_log(fake_env) if "control_reply" in e]
        assert len(replies) == 1
        body = replies[0]["response"]
        assert body["request_id"] == "req_1"
        assert body["response"]["behavior"] == "deny"
        assert "allow" not in json.dumps(replies[0])
        assert rec.of("permission-needed")[0]["text"] == PERMISSION_TEXT


class TestOffline:
    def test_api_retry_signals_offline_early_and_error_result_is_not_an_answer(
            self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("SINRED")
            assert rec.wait_count("turn-finished", 1)
        finally:
            s.stop()
        names = rec.names()
        assert "session-offline" in names
        assert names.index("session-offline") < names.index("turn-finished")
        assert len(rec.of("session-offline")) == 1  # una vez por turno, no por reintento
        finished = rec.of("turn-finished")[0]
        # subtype success + is_error true: no es una respuesta (no se lee).
        assert finished["is_error"] is True
        assert rec.of("text-delta") == []
        # El texto del error no se presenta como respuesta: va aparte.
        assert finished["text"] == ""
        assert "API Error" in finished["error"]

    def test_successful_turn_after_offline_is_normal(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("SINRED")
            assert rec.wait_count("turn-finished", 1)
            s.send_turn("hola")
            assert rec.wait_count("turn-finished", 2)
        finally:
            s.stop()
        assert rec.of("turn-finished")[1]["is_error"] is False
        assert len([e for e in read_log(fake_env) if "argv" in e]) == 1


class TestRestart:
    def test_process_death_mid_turn_ends_turn_and_restarts_on_next(self, workspace, fake_env):
        rec = Recorder()
        s = make_session(workspace, rec)
        try:
            s.send_turn("MUERE")
            assert rec.wait_count("turn-finished", 1)
            assert rec.of("turn-finished")[0]["is_error"] is True
            assert rec.wait_count("session-offline", 1)
            first_pid = [e["pid"] for e in read_log(fake_env) if "argv" in e][0]
            assert s.send_turn("otra vez")
            assert rec.wait_count("turn-finished", 2)
            assert rec.of("turn-finished")[1]["is_error"] is False
        finally:
            s.stop()
        starts = [e for e in read_log(fake_env) if "argv" in e]
        assert len(starts) == 2
        assert starts[1]["pid"] != first_pid
        # El reinicio retoma la misma sesión (identidad).
        assert "--resume" in starts[1]["argv"]

    def test_no_restart_loop_when_session_keeps_dying(self, workspace, fake_env, monkeypatch):
        monkeypatch.setenv("FAKE_CLAUDE_EXIT_AT_START", "1")
        rec = Recorder()
        s = make_session(workspace, rec, max_restarts=2)
        try:
            results = []
            for i in range(5):
                results.append(s.send_turn(f"t{i}"))
                deadline = time.monotonic() + 5
                while s.is_alive() and time.monotonic() < deadline:
                    time.sleep(0.02)
        finally:
            s.stop()
        # Como mucho max_restarts+1 arranques; luego se rinde sin bucle.
        assert results[-1] is False
        assert s.starts <= 3
        assert rec.of("session-offline")
        assert all(p.get("reason") for p in rec.of("session-offline"))

    def test_missing_binary_goes_offline_without_raising(self, workspace):
        rec = Recorder()
        s = ClaudeSession(workspace_dir=workspace, emit=rec,
                          command=["/no/existe/claude-falso"])
        try:
            assert s.send_turn("hola") is False
        finally:
            s.stop()
        assert rec.of("session-offline")
        assert rec.of("turn-started") == []
