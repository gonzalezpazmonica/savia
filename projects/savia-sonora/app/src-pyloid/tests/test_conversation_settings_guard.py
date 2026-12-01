"""SE-537 revisión #1682 P2-2 y P2-3 — Ajustes no guarda una conversación rota.

P2-2: encender la conversación (o un atajo de dictado) cuando su atajo choca
con otro encendido dejaba el interruptor encendido en la ventana y la
conversación apagada en `HotkeyService`, sin aviso. Ahora se rechaza antes de
escribir nada, y la persona ve el motivo.

P2-3: el directorio de Savia era texto libre. Ahora tiene que ser una ruta
absoluta a una carpeta que exista y tenga `.claude/`; vacío lo borra.
"""

import asyncio
import tempfile
from pathlib import Path

import pytest
import app_controller
from app_controller import AppController

# Antes del arreglo la clase no existe: el rojo cae en las aserciones, no al importar.
SettingsRejected = getattr(app_controller, "SettingsRejected", type("SettingsRejectedMissing", (Exception,), {}))


@pytest.fixture
def controller():
    from services.database import DatabaseService
    from services.hotkey import HotkeyService
    from services.settings import SettingsService

    with tempfile.TemporaryDirectory() as tmpdir:
        ctrl = AppController.__new__(AppController)
        ctrl.db = DatabaseService(Path(tmpdir) / "test.db")
        ctrl.settings_service = SettingsService(ctrl.db)
        ctrl.hotkey_service = HotkeyService()
        ctrl._dropped = 0

        def drop():
            ctrl._dropped += 1

        ctrl._drop_conversation_session = drop
        yield ctrl
        ctrl.hotkey_service.stop()


@pytest.fixture
def savia_dir(tmp_path):
    (tmp_path / ".claude").mkdir()
    return tmp_path


# ------------------------------------------------------------ P2-2 atajos


def test_enabling_conversation_with_a_clashing_hotkey_is_rejected(controller):
    controller.update_settings(holdHotkey="ctrl+win", holdHotkeyEnabled=True,
                               conversationHotkey="ctrl+win")
    with pytest.raises(SettingsRejected, match="Hold"):
        controller.update_settings(conversationHotkeyEnabled=True)
    assert controller.get_settings()["conversationHotkeyEnabled"] is False


def test_enabling_a_dictation_hotkey_that_clashes_with_conversation_is_rejected(controller):
    controller.update_settings(toggleHotkey="alt+win", toggleHotkeyEnabled=False,
                               conversationHotkey="alt+win", conversationHotkeyEnabled=True)
    with pytest.raises(SettingsRejected, match="Toggle"):
        controller.update_settings(toggleHotkeyEnabled=True)
    assert controller.get_settings()["toggleHotkeyEnabled"] is False
    assert controller.hotkey_service.conversation_enabled() is True


def test_rejected_update_writes_nothing(controller):
    controller.update_settings(holdHotkey="ctrl+win", holdHotkeyEnabled=True,
                               conversationHotkey="alt+win")
    with pytest.raises(SettingsRejected):
        controller.update_settings(language="es", conversationHotkey="ctrl+win",
                                   conversationHotkeyEnabled=True)
    settings = controller.get_settings()
    assert settings["language"] != "es"
    assert settings["conversationHotkey"] == "alt+win"
    assert settings["conversationHotkeyEnabled"] is False


def test_enabling_conversation_without_a_clash_is_saved(controller):
    controller.update_settings(holdHotkey="ctrl+win", holdHotkeyEnabled=True,
                               conversationHotkey="alt+win", conversationHotkeyEnabled=True)
    assert controller.get_settings()["conversationHotkeyEnabled"] is True
    assert controller.hotkey_service.conversation_enabled() is True


def test_a_clash_with_a_disabled_dictation_hotkey_is_allowed(controller):
    # Mismo criterio que HotkeyService: solo cuentan los atajos encendidos.
    controller.update_settings(toggleHotkey="alt+win", toggleHotkeyEnabled=False,
                               conversationHotkey="alt+win", conversationHotkeyEnabled=True)
    assert controller.hotkey_service.conversation_enabled() is True


def test_turning_conversation_off_is_always_allowed(controller):
    # Un estado antiguo que ya chocaba no atrapa a la persona: apagar se guarda.
    controller.settings_service.update_settings(
        hold_hotkey="ctrl+win", hold_hotkey_enabled=True,
        conversation_hotkey="ctrl+win", conversation_hotkey_enabled=True)
    controller.update_settings(conversationHotkeyEnabled=False)
    assert controller.get_settings()["conversationHotkeyEnabled"] is False


# ------------------------------------------------------ P2-3 directorio


def test_workspace_dir_with_claude_folder_is_saved(controller, savia_dir):
    controller.update_settings(conversationWorkspaceDir=str(savia_dir))
    assert controller.get_settings()["conversationWorkspaceDir"] == str(savia_dir)
    assert controller._dropped == 1


@pytest.mark.parametrize("make, reason", [
    (lambda base: base / "no-existe", "no existe"),
    (lambda base: base, "no tiene .claude/"),  # existe, pero sin .claude/
    (lambda base: "relativa/savia", "ruta absoluta"),
])
def test_invalid_workspace_dir_is_rejected_and_not_saved(controller, tmp_path, make, reason):
    bad = make(tmp_path)
    with pytest.raises(SettingsRejected, match=f"Directorio de Savia.*{reason}"):
        controller.update_settings(conversationWorkspaceDir=str(bad))
    assert controller.get_settings()["conversationWorkspaceDir"] == ""
    assert controller._dropped == 0


def test_relative_workspace_dir_is_rejected_even_if_it_resolves(controller, savia_dir, monkeypatch):
    # La sesión arranca con otro cwd: una ruta relativa válida aquí no lo es allí.
    monkeypatch.chdir(savia_dir.parent)
    with pytest.raises(SettingsRejected, match="ruta absoluta"):
        controller.update_settings(conversationWorkspaceDir=savia_dir.name)


def test_workspace_dir_that_is_a_file_is_rejected(controller, tmp_path):
    f = tmp_path / "fichero"
    f.write_text("x")
    with pytest.raises(SettingsRejected):
        controller.update_settings(conversationWorkspaceDir=str(f))


def test_empty_workspace_dir_clears_it(controller, savia_dir):
    controller.update_settings(conversationWorkspaceDir=str(savia_dir))
    controller.update_settings(conversationWorkspaceDir="")
    assert controller.get_settings()["conversationWorkspaceDir"] == ""


# ---------------------------------------------------------- RPC


def test_rpc_returns_the_reason_to_the_renderer(controller, tmp_path, monkeypatch):
    server = pytest.importorskip("server")
    from pyloid.rpc import RPCError

    monkeypatch.setattr(server, "get_controller", lambda: controller)
    with pytest.raises(RPCError, match="Directorio de Savia"):
        asyncio.run(server.update_settings(conversationWorkspaceDir=str(tmp_path / "no")))
