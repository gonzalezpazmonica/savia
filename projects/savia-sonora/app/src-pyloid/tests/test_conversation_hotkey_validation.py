"""SE-537 revisión #1682 P1: el atajo de conversación se elige en Ajustes.

validate_hotkey es lo que usa la ventana para avisar de choques al capturar un
atajo. Tiene que conocer el atajo de conversación en los dos sentidos: un
atajo de dictado que pisa el de conversación (si está encendido) es un choque,
y al validar el propio atajo de conversación no se compara consigo mismo.
"""

import asyncio
import inspect

import pytest


class _FakeController:
    def __init__(self, settings):
        self._settings = settings

    def get_settings(self):
        return dict(self._settings)


def _validate(monkeypatch, settings, hotkey, exclude=None):
    server = pytest.importorskip("server")
    monkeypatch.setattr(server, "get_controller", lambda: _FakeController(settings))
    fn = server.validate_hotkey
    result = fn(hotkey, exclude)
    if inspect.isawaitable(result):
        result = asyncio.run(result)
    return result


BASE = {
    "holdHotkey": "ctrl+win",
    "toggleHotkey": "ctrl+shift+win",
    "conversationHotkey": "alt+win",
    "conversationHotkeyEnabled": True,
}


def test_dictation_hotkey_clashing_with_conversation_is_rejected(monkeypatch):
    result = _validate(monkeypatch, BASE, "alt+win", "holdHotkey")
    assert result["conflicts"] is True
    assert result["valid"] is False


def test_conversation_hotkey_is_not_compared_with_itself(monkeypatch):
    result = _validate(monkeypatch, BASE, "alt+win", "conversationHotkey")
    assert result["conflicts"] is False
    assert result["valid"] is True


def test_conversation_hotkey_clashing_with_hold_is_rejected(monkeypatch):
    result = _validate(monkeypatch, BASE, "ctrl+win", "conversationHotkey")
    assert result["conflicts"] is True


def test_disabled_conversation_hotkey_does_not_block_dictation(monkeypatch):
    settings = dict(BASE, conversationHotkeyEnabled=False)
    result = _validate(monkeypatch, settings, "alt+win", "holdHotkey")
    assert result["conflicts"] is False
