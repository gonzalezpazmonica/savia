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
        ctrl.transcription_service.load_model.assert_called_once_with(
            s.model, s.device, local_files_only=True)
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
        ctrl.transcription_service.load_model.assert_called_once_with(
            s.model, s.device, local_files_only=True)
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


def sync_threads(monkeypatch):
    import threading

    class RunNow:
        def __init__(self, target=None, daemon=None, **kwargs):
            self._target = target

        def start(self):
            self._target()

    monkeypatch.setattr(threading, "Thread", RunNow)


def settings_controller(monkeypatch, s):
    ctrl, events = bare_controller()
    ctrl.settings_service = Mock(get_settings=lambda: s, update_settings=lambda **kw: s)
    ctrl.audio_service = Mock()
    ctrl.hotkey_service = Mock()
    sync_threads(monkeypatch)
    return ctrl, events


class TestSettingsChangeWithColdCache:
    """Revisión sonora-junta P1-1: Ajustes recargaba Whisper sin mirar la caché."""

    def test_device_change_downloads_nothing(self, empty_hf_cache, no_network, monkeypatch):
        from services.transcription import TranscriptionService
        s = Settings()
        ctrl, events = settings_controller(monkeypatch, s)
        ctrl._load_whisper_at_startup(s)
        assert ctrl._whisper_missing is True
        ctrl.transcription_service = TranscriptionService()
        events.clear()
        ctrl.update_settings(device="cpu")
        assert no_network == []
        assert ctrl._model_loaded is False
        assert ctrl._whisper_missing is True
        missing = [p for n, p in events if n == "model-missing"]
        assert len(missing) == 1
        assert missing[0]["model"] == s.model

    def test_model_change_to_uncached_model_loads_nothing(self, monkeypatch):
        s = Settings(model="base")
        ctrl, events = settings_controller(monkeypatch, s)
        ctrl._whisper_missing = False
        ctrl._is_whisper_cached = lambda model: False
        ctrl.update_settings(model="base")
        ctrl.transcription_service.load_model.assert_not_called()
        assert ctrl._whisper_missing is True
        assert "model-missing" in names(events)


class TestSettingsChangeClearsMissing:
    """Revisión sonora-junta P1-2: elegir otro modelo no desbloqueaba la conversación."""

    def test_selecting_a_cached_model_unblocks_conversation(self, monkeypatch):
        s = Settings(model="base")
        ctrl, events = settings_controller(monkeypatch, s)
        ctrl._is_whisper_cached = lambda model: model == "base"
        ctrl._load_whisper_at_startup(Settings(model="tiny"))
        assert ctrl._whisper_missing is True
        ctrl.update_settings(model="base")
        ctrl.transcription_service.load_model.assert_called_once_with(
            "base", s.device, local_files_only=True)
        assert ctrl._model_loaded is True
        assert ctrl._whisper_missing is False
        assert ("model-ready", {"model": "base"}) in events

    def test_failed_load_keeps_conversation_blocked(self, monkeypatch):
        s = Settings(model="base")
        ctrl, events = settings_controller(monkeypatch, s)
        ctrl._is_whisper_cached = lambda model: True
        ctrl._whisper_missing = True
        ctrl.transcription_service.load_model.side_effect = RuntimeError("corrupt")
        ctrl.update_settings(model="base")
        assert ctrl._whisper_missing is True
        assert "model-ready" not in names(events)


@pytest.fixture
def db(tmp_path):
    from services.database import DatabaseService
    return DatabaseService(tmp_path / "test.db")


# Mismo patrón que Kokoro (speech_engine.KokoroEngine.load): comprobar que los
# ficheros están en la caché y, además, cargar sin permiso de red. Antes,
# Whisper solo miraba que hubiera un snapshot y cargaba con WhisperModel(repo),
# que baja lo que falte de Hugging Face.

def fake_whisper_snapshot(cache, model_name, files):
    from services.model_catalog import get_repo_id
    repo = cache / ("models--" + get_repo_id(model_name).replace("/", "--"))
    snap = repo / "snapshots" / "abc123"
    snap.mkdir(parents=True)
    (repo / "refs").mkdir()
    (repo / "refs" / "main").write_text("abc123")
    for name in files:
        (snap / name).write_text("x")
    return snap


class TestCacheCheckLikeKokoro:
    def test_snapshot_without_weights_is_not_cached(self, empty_hf_cache, no_network):
        from services.model_manager import ModelManager
        fake_whisper_snapshot(empty_hf_cache, "small", ["config.json", "tokenizer.json"])
        assert ModelManager().is_model_cached("small") is False
        assert no_network == []

    def test_complete_snapshot_is_cached(self, empty_hf_cache, no_network):
        from services.model_manager import ModelManager
        fake_whisper_snapshot(empty_hf_cache, "small", ["config.json", "model.bin", "tokenizer.json"])
        assert ModelManager().is_model_cached("small") is True
        assert no_network == []


class TestLoadWithoutNetwork:
    def test_conversation_load_is_cache_only(self, monkeypatch):
        import services.transcription as transcription
        fake = Mock()
        monkeypatch.setattr(transcription, "WhisperModel", fake)
        transcription.TranscriptionService().load_model("small", "cpu", local_files_only=True)
        assert fake.call_args.kwargs["local_files_only"] is True

    def test_cpu_fallback_stays_cache_only(self, monkeypatch):
        import services.transcription as transcription
        calls = []

        def fake(repo, **kwargs):
            calls.append(kwargs)
            if kwargs.get("device") == "cuda":
                raise RuntimeError("no cuda")
            return Mock()

        monkeypatch.setattr(transcription, "WhisperModel", fake)
        monkeypatch.setattr(transcription, "resolve_device", lambda pref: "cuda")
        transcription.TranscriptionService().load_model("small", "cuda", local_files_only=True)
        assert [c["local_files_only"] for c in calls] == [True, True]

    def test_meetings_load_keeps_its_behaviour(self, monkeypatch):
        # La vista de reuniones no cambia en SE-537: su carga no se toca.
        import services.transcription as transcription
        fake = Mock()
        monkeypatch.setattr(transcription, "WhisperModel", fake)
        transcription.TranscriptionService().load_model("small", "cpu")
        assert fake.call_args.kwargs.get("local_files_only", False) is False
