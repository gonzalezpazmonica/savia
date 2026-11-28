"""SE-537 S1 — atajo de conversación separado del de dictado.

Arbitraje en HotkeyService (un solo modo activo a la vez) y en el
controlador: el dictado sigue pegando en el cursor y nunca envía nada a la
sesión; la conversación transcribe en local y manda el texto como turno, sin
pegar ni guardar en el historial del dictado. Sesión FALSA (espía).
"""

from unittest.mock import Mock

import numpy as np
import pytest

from services.conversation.pipeline import ConversationPipeline
from services.dictation import DictationPipeline
from services.hotkey import HotkeyService
from services.settings import Settings


class SpySession:
    def __init__(self, accept=True):
        self.turns = []
        self.accept = accept

    def send_turn(self, text):
        self.turns.append(text)
        return self.accept


# ---------------------------------------------------------------- hotkey ----

def make_hotkeys():
    hk = HotkeyService()
    calls = []
    hk.set_callbacks(on_activate=lambda: calls.append("dict-on"),
                     on_deactivate=lambda: calls.append("dict-off"))
    hk.set_conversation_callbacks(on_start=lambda: calls.append("conv-on"),
                                  on_end=lambda: calls.append("conv-off"))
    hk.configure(hold_hotkey="ctrl+win", hold_enabled=True,
                 conversation_hotkey="alt+win", conversation_enabled=True)
    return hk, calls


class TestHotkeyArbitration:
    def test_conversation_hotkey_triggers_only_conversation(self):
        hk, calls = make_hotkeys()
        hk._pressed_keys = {"alt", "win"}
        hk._check_hotkey_combo_press()
        assert calls == ["conv-on"]
        assert hk.get_active_mode() == "conversation"
        hk._release_key("alt")
        assert calls == ["conv-on", "conv-off"]
        assert hk.get_active_mode() is None

    def test_dictation_hotkey_triggers_only_dictation(self):
        hk, calls = make_hotkeys()
        hk._pressed_keys = {"ctrl", "win"}
        hk._check_hotkey_combo_press()
        assert calls == ["dict-on"]
        hk._release_key("ctrl")
        assert calls == ["dict-on", "dict-off"]

    def test_dictation_ignored_while_conversation_active(self):
        hk, calls = make_hotkeys()
        hk._pressed_keys = {"alt", "win"}
        hk._check_hotkey_combo_press()
        hk._pressed_keys = {"alt", "win", "ctrl"}
        hk._check_hotkey_combo_press()
        assert calls == ["conv-on"]

    def test_conversation_ignored_while_dictating(self):
        hk, calls = make_hotkeys()
        hk._pressed_keys = {"ctrl", "win"}
        hk._check_hotkey_combo_press()
        hk._pressed_keys = {"ctrl", "win", "alt"}
        hk._check_hotkey_combo_press()
        assert calls == ["dict-on"]

    def test_conversation_hotkey_equal_to_dictation_is_disabled(self):
        hk, calls = make_hotkeys()
        hk.configure(conversation_hotkey="win+ctrl")
        assert hk.conversation_enabled() is False
        hk._pressed_keys = {"ctrl", "win"}
        hk._check_hotkey_combo_press()
        assert calls == ["dict-on"]

    def test_conversation_disabled_by_default(self):
        hk = HotkeyService()
        assert hk.conversation_enabled() is False


# --------------------------------------------------------------- pipelines ---

AUDIO = np.zeros(1600, dtype=np.float32)


@pytest.fixture
def db(tmp_path):
    from services.database import DatabaseService
    return DatabaseService(tmp_path / "test.db")


def make_dictation(db, transcript="hola mundo"):
    settings_service = Mock()
    settings_service.get_settings.return_value = Settings()
    transcription = Mock()
    transcription.transcribe.return_value = transcript
    clipboard = Mock()
    pipeline = DictationPipeline(
        settings_service=settings_service,
        transcription_service=transcription,
        clipboard_service=clipboard,
        db=db,
        audio_service=Mock(CHANNELS=1, SAMPLE_RATE=16000),
        is_model_loaded=lambda: True,
        is_model_loading=lambda: False,
    )
    return pipeline, transcription, clipboard


class TestConversationPipeline:
    def test_transcribes_locally_and_sends_turn_without_pasting(self, db):
        dictation, transcription, clipboard = make_dictation(db, "¿cómo van las PR de hoy?")
        session = SpySession()
        conv = ConversationPipeline(dictation=dictation, session=session)
        assert conv.run(AUDIO) == "¿cómo van las PR de hoy?"
        transcription.transcribe.assert_called_once()
        assert session.turns == ["¿cómo van las PR de hoy?"]
        clipboard.paste_at_cursor.assert_not_called()
        assert db.get_history() == []

    def test_empty_transcript_sends_nothing(self, db):
        dictation, _, _ = make_dictation(db, "")
        session = SpySession()
        assert ConversationPipeline(dictation=dictation, session=session).run(AUDIO) == ""
        assert session.turns == []

    def test_turn_text_is_plain_text_without_audio(self, db):
        dictation, _, _ = make_dictation(db, "hola")
        session = SpySession()
        ConversationPipeline(dictation=dictation, session=session).run(AUDIO)
        assert all(isinstance(t, str) for t in session.turns)
        assert ".wav" not in session.turns[0]


# -------------------------------------------------------------- controller ---

class FakeAudio:
    CHANNELS = 1
    SAMPLE_RATE = 16000

    def __init__(self):
        self.recording = False

    def start_recording(self):
        self.recording = True

    def stop_recording(self):
        self.recording = False
        return AUDIO


def make_controller(db):
    from app_controller import AppController
    dictation, transcription, clipboard = make_dictation(db, "texto dictado")
    ctrl = AppController.__new__(AppController)
    ctrl.db = db
    ctrl.audio_service = FakeAudio()
    ctrl.hotkey_service = HotkeyService()
    ctrl.dictation = dictation
    ctrl._popup_enabled = True
    ctrl._on_recording_start = None
    ctrl._on_recording_stop = None
    ctrl._on_transcription_complete = None
    ctrl._on_error = None
    ctrl._run_in_background = lambda fn: fn()  # síncrono en el test
    ctrl.settings_service = Mock(get_settings=lambda: Settings())  # sin workspace
    events = []
    session = SpySession()
    ctrl._conversation_session = session
    ctrl._conversation_event_emitter = lambda name, payload=None: events.append(name)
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
    return ctrl, session, clipboard, events


def press_and_release(hk, keys):
    hk._pressed_keys = set(keys)
    hk._check_hotkey_combo_press()
    hk._release_key(keys[0])
    hk._pressed_keys = set()


class TestControllerArbitration:
    def test_dictation_pastes_and_never_sends_to_session(self, db):
        ctrl, session, clipboard, events = make_controller(db)
        press_and_release(ctrl.hotkey_service, ["ctrl", "win"])
        clipboard.paste_at_cursor.assert_called_once_with("texto dictado")
        assert session.turns == []
        assert "listen-start" not in events

    def test_conversation_sends_turn_and_does_not_paste(self, db):
        ctrl, session, clipboard, events = make_controller(db)
        press_and_release(ctrl.hotkey_service, ["alt", "win"])
        assert session.turns == ["texto dictado"]
        clipboard.paste_at_cursor.assert_not_called()
        assert events[:2] == ["listen-start", "listen-end"]

    def test_dictation_after_conversation_still_sends_nothing(self, db):
        ctrl, session, clipboard, _ = make_controller(db)
        press_and_release(ctrl.hotkey_service, ["alt", "win"])
        press_and_release(ctrl.hotkey_service, ["ctrl", "win"])
        press_and_release(ctrl.hotkey_service, ["ctrl", "win"])
        assert session.turns == ["texto dictado"]
        assert clipboard.paste_at_cursor.call_count == 2

    def test_conversation_without_session_reports_offline(self, db):
        ctrl, _, clipboard, events = make_controller(db)
        ctrl._conversation_session = None
        ctrl._conversation_session_error = "workspace no configurado"
        press_and_release(ctrl.hotkey_service, ["alt", "win"])
        assert "session-offline" in events
        clipboard.paste_at_cursor.assert_not_called()
