"""SE-537 S1 — los eventos de conversación viajan por ui_event_bridge.

Todo nombre que emite la sesión o el controlador tiene que estar en la lista
que main.py registra en el puente; un nombre fuera de la lista se perdería
en silencio (contrato del puente: sin handler, se descarta)."""

import re
import sys
import time
from pathlib import Path

import pytest

from services.conversation.events import CONVERSATION_EVENTS

SRC = Path(__file__).resolve().parents[1]
FAKE = Path(__file__).parent / "fixtures" / "fake_claude_stream.py"


def emitted_names(path: Path, pattern: str) -> set[str]:
    return set(re.findall(pattern, path.read_text(encoding="utf-8")))


def test_every_session_event_is_registered():
    names = emitted_names(SRC / "services/conversation/claude_session.py",
                          r'self\._emit\(\s*"([a-z-]+)"')
    assert names, "el patrón debe encontrar los emisores"
    assert names <= set(CONVERSATION_EVENTS), names - set(CONVERSATION_EVENTS)


def test_every_controller_event_is_registered():
    names = emitted_names(SRC / "app_controller.py",
                          r'self\._emit_conversation\(\s*"([a-z-]+)"')
    assert {"listen-start", "listen-end", "session-offline"} <= names
    assert names <= set(CONVERSATION_EVENTS)


def test_required_s1_events_exist():
    for name in ("turn-started", "text-delta", "turn-finished",
                 "permission-needed", "session-offline"):
        assert name in CONVERSATION_EVENTS


def test_main_registers_the_shared_list():
    main = (SRC / "main.py").read_text(encoding="utf-8")
    assert "from services.conversation.events import CONVERSATION_EVENTS" in main
    assert "_bridge.on(_conversation_event" in main


def test_session_events_cross_the_bridge(tmp_path):
    pytest.importorskip("PySide6")
    from PySide6.QtCore import QCoreApplication
    from services.conversation.claude_session import ClaudeSession
    from services.ui_event_bridge import UiEventBridge

    app = QCoreApplication.instance() or QCoreApplication([])
    bridge = UiEventBridge()
    got = []
    for name in CONVERSATION_EVENTS:
        bridge.on(name, lambda payload, n=name: got.append((n, payload)))
    session = ClaudeSession(workspace_dir=tmp_path, emit=bridge.emit_event,
                            command=[sys.executable, str(FAKE)])
    try:
        assert session.send_turn("hola")
        deadline = time.monotonic() + 10
        while not any(n == "turn-finished" for n, _ in got) and time.monotonic() < deadline:
            app.processEvents()
            time.sleep(0.005)
    finally:
        session.stop()
    names = [n for n, _ in got]
    assert names[0] == "turn-started"
    assert "text-delta" in names
    assert names[-1] == "turn-finished"
