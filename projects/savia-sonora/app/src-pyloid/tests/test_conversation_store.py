"""SE-537 — la conversación se guarda en local en `conversaciones/`.

Spec (criterio transversal y D7): el historial de texto de la conversación,
con las respuestas, va a `~/.savia/transcriptor/conversaciones/` con el mismo
tratamiento N3 que las reuniones. El audio solo si la persona lo activa; por
defecto no se guarda. Nada de lo guardado se envía a la sesión.

Unidad del almacén + punta a punta con el controlador real y la sesión FALSA.
"""

import json
import stat
import wave
from unittest.mock import Mock

import numpy as np

from services.conversation.claude_session import OFFLINE_TEXT
from services.conversation.store import ConversationStore
from services.paths import conversations_dir, data_root
from services.settings import RPC_SETTINGS_FIELDS, Settings

from tests.test_conversation_integration import (  # noqa: F401 — fixtures
    db,
    fake_log,
    make_rig,
    wait_for,
)


def mode(path):
    return stat.S_IMODE(path.stat().st_mode)


class TestPaths:
    def test_conversations_dir_under_data_root(self):
        assert conversations_dir() == data_root() / "conversaciones"


class TestSettings:
    def test_audio_not_saved_by_default(self):
        assert Settings().conversation_save_audio is False

    def test_person_decides_from_settings(self):
        # La persona lo cambia en Ajustes: va por la superficie RPC.
        assert "conversation_save_audio" in RPC_SETTINGS_FIELDS


class TestStore:
    def test_nothing_on_disk_until_first_turn(self, tmp_path):
        root = tmp_path / "conversaciones"
        ConversationStore(root)
        assert not root.exists()

    def test_turns_go_to_one_folder_with_meta_and_markdown(self, tmp_path):
        store = ConversationStore(tmp_path / "conversaciones")
        store.add_user("¿cómo van las PR de hoy?")
        store.on_session_event("turn-finished", {"turn_id": 1, "text": "Van bien.", "is_error": False})
        store.add_user("gracias")
        store.on_session_event("turn-finished", {"turn_id": 2, "text": "De nada.", "is_error": False})

        folders = [p for p in (tmp_path / "conversaciones").iterdir() if p.is_dir()]
        assert len(folders) == 1
        folder = folders[0]
        text = (folder / "conversacion.md").read_text(encoding="utf-8")
        order = [text.index(s) for s in ("¿cómo van las PR de hoy?", "Van bien.", "gracias", "De nada.")]
        assert order == sorted(order)
        assert "**Tú:**" in text and "**Savia:**" in text
        meta = json.loads((folder / "meta.json").read_text(encoding="utf-8"))
        assert meta["turns"] == 2
        assert meta["digested"] is False
        assert meta["audio_saved"] is False
        assert meta["started_at"]

    def test_n3_permissions(self, tmp_path):
        root = tmp_path / "conversaciones"
        store = ConversationStore(root)
        store.add_user("hola")
        folder = next(root.iterdir())
        assert mode(root) == 0o700
        assert mode(folder) == 0o700
        assert mode(folder / "conversacion.md") == 0o600
        assert mode(folder / "meta.json") == 0o600

    def test_cancelled_and_offline_are_recorded_as_such(self, tmp_path):
        store = ConversationStore(tmp_path / "conversaciones")
        store.add_user("borra… no, no borres")
        store.on_session_event("turn-finished", {"turn_id": 1, "text": "Empiezo", "is_error": True,
                                                 "cancelled": True})
        store.add_user("hola")
        store.on_session_event("session-offline", {"text": OFFLINE_TEXT})
        text = store.folder.joinpath("conversacion.md").read_text(encoding="utf-8")
        assert "Empiezo" in text and "(trabajo parado)" in text
        assert OFFLINE_TEXT in text

    def test_ignores_events_that_are_not_answers(self, tmp_path):
        root = tmp_path / "conversaciones"
        store = ConversationStore(root)
        for name in ("turn-started", "text-delta", "tool-running", "speech-started"):
            store.on_session_event(name, {"text": "x"})
        assert not root.exists()

    def test_audio_written_as_wav_only_when_asked(self, tmp_path):
        store = ConversationStore(tmp_path / "conversaciones")
        store.add_user("hola")
        assert list(store.folder.glob("*.wav")) == []
        path = store.save_audio(np.zeros(1600, dtype=np.float32), sample_rate=16000, channels=1)
        assert path.parent == store.folder and path.suffix == ".wav"
        assert mode(path) == 0o600
        with wave.open(str(path)) as wf:
            assert wf.getframerate() == 16000 and wf.getnframes() == 1600
        meta = json.loads((store.folder / "meta.json").read_text(encoding="utf-8"))
        assert meta["audio_saved"] is True


def conversation_folder(tmp_path):
    root = tmp_path / "conversaciones"
    folders = [p for p in root.iterdir() if p.is_dir()] if root.exists() else []
    assert len(folders) == 1, folders
    return folders[0]


class TestEndToEnd:
    def test_turn_and_answer_are_saved_without_audio(self, make_rig, tmp_path):
        rig = make_rig(transcript="FRASES por favor")
        rig.talk()
        assert wait_for(lambda: rig.finished())
        folder = conversation_folder(tmp_path)
        assert wait_for(lambda: "Segunda frase." in (folder / "conversacion.md").read_text("utf-8"))
        text = (folder / "conversacion.md").read_text(encoding="utf-8")
        assert "FRASES por favor" in text
        assert "Primera frase. Segunda frase." in text
        assert list(folder.glob("*.wav")) == []

    def test_audio_saved_when_the_person_turns_it_on(self, make_rig, tmp_path):
        rig = make_rig(transcript="FRASES por favor")
        rig.ctrl.settings_service = Mock(get_settings=lambda: Settings(conversation_save_audio=True))
        rig.talk()
        assert wait_for(lambda: rig.finished())
        folder = conversation_folder(tmp_path)
        assert len(list(folder.glob("*.wav"))) == 1

    def test_saved_files_never_reach_the_session(self, make_rig, tmp_path, fake_log):
        rig = make_rig(transcript="FRASES por favor")
        rig.ctrl.settings_service = Mock(get_settings=lambda: Settings(conversation_save_audio=True))
        rig.talk()
        assert wait_for(lambda: rig.finished())
        sent = fake_log.read_text(encoding="utf-8")
        assert "conversaciones" not in sent
        assert ".wav" not in sent
        assert str(tmp_path) not in sent.replace(str(tmp_path / "ws"), "")

    def test_offline_turn_is_saved_with_the_fixed_phrase(self, make_rig, tmp_path):
        rig = make_rig(transcript="SINRED hola")
        rig.talk()
        assert wait_for(lambda: rig.finished())
        folder = conversation_folder(tmp_path)
        assert wait_for(lambda: OFFLINE_TEXT in (folder / "conversacion.md").read_text("utf-8"))

    def test_dictation_saves_nothing_in_conversaciones(self, make_rig, tmp_path):
        rig = make_rig(transcript="dictado normal")
        rig.talk(keys=("ctrl", "win"))
        assert not (tmp_path / "conversaciones").exists()

    def test_store_failure_never_blocks_the_turn(self, make_rig, tmp_path):
        rig = make_rig(transcript="FRASES por favor")
        broken = Mock()
        broken.add_user.side_effect = OSError("disco lleno")
        broken.on_session_event.side_effect = OSError("disco lleno")
        rig.ctrl._conversation_store = broken
        rig.talk()
        assert wait_for(lambda: rig.finished())
        assert rig.finished()[-1]["is_error"] is False

