"""SE-537 S1 — los eventos de conversación viajan por ui_event_bridge.

Todo nombre que emite la sesión o el controlador tiene que estar en la lista
que app_main.py registra en el puente; un nombre fuera de la lista se perdería
en silencio (contrato del puente: sin handler, se descarta)."""

import re
import sys
import time
from pathlib import Path

import pytest

from services.conversation.events import CONVERSATION_EVENTS, SPEECH_EVENTS, UI_EVENTS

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
                          # session-offline va por _on_session_event (voz + UI).
                          r'self\._(?:emit_conversation|on_session_event)\(\s*"([a-z-]+)"')
    assert {"listen-start", "listen-end", "session-offline"} <= names
    # El controlador también emite speech-unavailable si el worker no arranca.
    assert names <= set(UI_EVENTS), names - set(UI_EVENTS)


def test_required_s1_events_exist():
    for name in ("turn-started", "text-delta", "turn-finished",
                 "permission-needed", "session-offline"):
        assert name in CONVERSATION_EVENTS


def test_main_registers_the_shared_list():
    main = (SRC / "app_main.py").read_text(encoding="utf-8")
    assert "from services.conversation.events import UI_EVENTS" in main
    assert "for _conversation_event in UI_EVENTS:" in main
    assert "_bridge.on(_conversation_event" in main


def test_every_speech_event_is_registered():
    """SE-537 S2 / SE-538 S2: lo que emite el worker de voz cruza el puente."""
    names = emitted_names(SRC / "services/conversation/tts_worker.py",
                          r'emit\(\s*"(speech-[a-z-]+)"')
    assert {"speech-level", "speech-started", "speech-finished",
            "speech-interrupted", "speech-unavailable"} <= names
    assert names <= set(SPEECH_EVENTS), names - set(SPEECH_EVENTS)
    assert set(UI_EVENTS) == set(CONVERSATION_EVENTS) | set(SPEECH_EVENTS)


def test_speech_level_crosses_the_bridge():
    pytest.importorskip("PySide6")
    from PySide6.QtCore import QCoreApplication
    from services.ui_event_bridge import UiEventBridge

    app = QCoreApplication.instance() or QCoreApplication([])
    bridge = UiEventBridge()
    got = []
    for name in UI_EVENTS:
        bridge.on(name, lambda payload, n=name: got.append((n, payload)))
    level = {"epoch": 3, "seq": 0, "rms": 0.2, "t": 1.0}
    bridge.emit_event("speech-level", level)
    deadline = time.monotonic() + 5
    while not got and time.monotonic() < deadline:
        app.processEvents()
        time.sleep(0.005)
    assert got == [("speech-level", level)]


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
