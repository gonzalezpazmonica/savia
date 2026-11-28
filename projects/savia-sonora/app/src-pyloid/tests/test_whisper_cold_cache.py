"""SE-537 AC «Negativo, caché fría» — Whisper.

Con la caché de Hugging Face vacía y la red bloqueada, el arranque no carga ni
descarga Whisper: lo dice con «falta el modelo de voz» y deja la descarga como
acción de la persona en Ajustes. Con el modelo en caché, se carga igual que
antes. Hallazgo de mac-arranque: initialize() lanzaba load_model sin mirar la
caché, y faster-whisper lo bajaba de la red sin pedirlo.
"""

import socket
from unittest.mock import Mock

import pytest

from services.settings import Settings
from tests.test_conversation_arbitration import make_controller, press_and_release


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


@pytest.fixture
def empty_hf_cache(tmp_path, monkeypatch):
    import huggingface_hub.constants as constants
    cache = tmp_path / "hf-cache"
    cache.mkdir()
    monkeypatch.setattr(constants, "HF_HUB_CACHE", str(cache))
    monkeypatch.delenv("HF_HUB_OFFLINE", raising=False)
    return cache


def bare_controller():
    from app_controller import AppController
    ctrl = AppController.__new__(AppController)
    ctrl.transcription_service = Mock()
    ctrl.settings_service = Mock(get_settings=lambda: Settings())
    ctrl._model_loaded = False
    ctrl._model_loading = False
    ctrl._on_error = None
    ctrl._run_in_background = lambda fn: fn()
    events = []
    ctrl._conversation_event_emitter = lambda name, payload=None: events.append((name, payload or {}))
    return ctrl, events


def names(events):
    return [n for n, _ in events]


class TestStartup:
    def test_cold_cache_loads_nothing_and_says_so(self, empty_hf_cache, no_network):
        ctrl, events = bare_controller()
        ctrl._load_whisper_at_startup(Settings())
        ctrl.transcription_service.load_model.assert_not_called()
        assert ctrl._model_loaded is False
        assert no_network == []
        missing = [p for n, p in events if n == "model-missing"]
        assert len(missing) == 1
        assert "falta el modelo de voz" in missing[0]["message"]
        assert "Ajustes" in missing[0]["message"]
        assert missing[0]["model"] == Settings().model

    def test_warm_cache_loads_like_before(self):
        ctrl, events = bare_controller()
        ctrl._is_whisper_cached = lambda model: True
        s = Settings()
        ctrl._load_whisper_at_startup(s)
        ctrl.transcription_service.load_model.assert_called_once_with(s.model, s.device)
        assert ctrl._model_loaded is True
        assert "model-missing" not in names(events)


class TestConversationWithoutModel:
    def test_hotkey_says_model_missing_and_sends_nothing(self, db):
        ctrl, session, clipboard, _ = make_controller(db)
        events = []
        ctrl._conversation_event_emitter = lambda name, payload=None: events.append((name, payload or {}))
        ctrl._whisper_missing = True
        press_and_release(ctrl.hotkey_service, ["alt", "win"])
        assert "model-missing" in names(events)
        assert "listen-start" not in names(events)
        assert ctrl.audio_service.recording is False
        assert session.turns == []
        ctrl.dictation.transcription_service.transcribe.assert_not_called()
        clipboard.paste_at_cursor.assert_not_called()


class TestDownloadFromSettings:
    def test_download_of_the_configured_model_loads_it(self):
        ctrl, events = bare_controller()
        ctrl._whisper_missing = True
        s = Settings()
        ctrl.on_model_downloaded(s.model, True)
        ctrl.transcription_service.load_model.assert_called_once_with(s.model, s.device)
        assert ctrl._model_loaded is True
        assert ctrl._whisper_missing is False
        assert "model-ready" in names(events)

    def test_other_or_failed_download_loads_nothing(self):
        ctrl, _ = bare_controller()
        ctrl._whisper_missing = True
        ctrl.on_model_downloaded("otro-modelo", True)
        ctrl.on_model_downloaded(Settings().model, False)
        ctrl.transcription_service.load_model.assert_not_called()
        assert ctrl._whisper_missing is True


@pytest.fixture
def db(tmp_path):
    from services.database import DatabaseService
    return DatabaseService(tmp_path / "test.db")
