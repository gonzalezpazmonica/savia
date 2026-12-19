"""SE-537 pregunta abierta 3 — backend de atajos para macOS.

Sin macOS real: el oyente de teclado (pynput) y la comprobación de
Accesibilidad se sustituyen por dobles. Corre en Linux.
"""

from types import SimpleNamespace

import pytest

from services import hotkey_macos
from services.hotkey import HotkeyService, select_backend
from services.hotkey_macos import (
    ACCESSIBILITY_MESSAGE,
    MacHotkeyBackend,
    key_to_name,
)


# ------------------------------------------------------------- dobles ----

def special(name):
    """Imita pynput.keyboard.Key.<name> (tiene .name)."""
    return SimpleNamespace(name=name)


def keycode(vk=None, char=None):
    """Imita pynput.keyboard.KeyCode (vk y char, sin .name)."""
    return SimpleNamespace(vk=vk, char=char)


class FakeListener:
    """Doble de pynput.keyboard.Listener: guarda los callbacks."""

    instances = []

    def __init__(self, on_press, on_release, alive=True):
        self.on_press = on_press
        self.on_release = on_release
        self.started = False
        self.stopped = False
        self._alive = alive
        FakeListener.instances.append(self)

    def start(self):
        self.started = True

    def wait(self):
        pass

    def is_alive(self):
        return self._alive and not self.stopped

    def stop(self):
        self.stopped = True


def make_mac_service(trusted=True, alive=True):
    FakeListener.instances = []
    hk = HotkeyService(backend="macos")
    calls = []
    hk.set_callbacks(on_activate=lambda: calls.append("dict-on"),
                     on_deactivate=lambda: calls.append("dict-off"))
    hk.set_conversation_callbacks(on_start=lambda: calls.append("conv-on"),
                                  on_end=lambda: calls.append("conv-off"))
    hk.configure(hold_hotkey="ctrl+win", hold_enabled=True,
                 toggle_hotkey="ctrl+shift+win", toggle_enabled=False,
                 conversation_hotkey="alt+win", conversation_enabled=True)
    hk._mac_backend = MacHotkeyBackend(
        hk,
        listener_factory=lambda on_press, on_release: FakeListener(
            on_press, on_release, alive=alive),
        ax_check=lambda: trusted,
    )
    return hk, calls


# ------------------------------------------------- selección de backend ----

class TestBackendSelection:
    @pytest.mark.parametrize("platform,expected", [
        ("linux", "evdev"),
        ("darwin", "macos"),
        ("win32", "keyboard"),
    ])
    def test_backend_por_plataforma(self, platform, expected):
        assert select_backend(platform) == expected

    def test_servicio_en_mac_no_usa_keyboard_ni_evdev(self, monkeypatch):
        hk, _ = make_mac_service()

        def boom():
            raise AssertionError("no debe usarse en macOS")

        monkeypatch.setattr(hk, "_register_hotkeys_keyboard", boom)
        monkeypatch.setattr(hk, "_register_hotkeys_evdev", boom)
        hk.start()
        assert FakeListener.instances and FakeListener.instances[0].started
        hk.stop()
        assert FakeListener.instances[0].stopped


# ------------------------------------------------------ nombres de tecla ----

class TestKeyNames:
    @pytest.mark.parametrize("pynput_name,expected", [
        ("cmd", "win"), ("cmd_l", "win"), ("cmd_r", "win"),
        ("ctrl", "ctrl"), ("ctrl_r", "ctrl"),
        ("alt", "alt"), ("alt_l", "alt"), ("alt_r", "alt"), ("alt_gr", "alt"),
        ("shift", "shift"), ("shift_r", "shift"),
        ("space", "space"), ("enter", "enter"), ("esc", "esc"), ("f5", "f5"),
    ])
    def test_teclas_especiales(self, pynput_name, expected):
        assert key_to_name(special(pynput_name)) == expected

    def test_letra_por_codigo_virtual_aunque_option_cambie_el_caracter(self):
        # Option+R en el Mac produce «®»: manda el código virtual (R = 15).
        assert key_to_name(keycode(vk=15, char="®")) == "r"

    def test_letra_por_caracter_si_no_hay_codigo(self):
        assert key_to_name(keycode(vk=None, char="K")) == "k"

    def test_tecla_desconocida(self):
        assert key_to_name(special("media_play_pause")) is None
        assert key_to_name(keycode(vk=None, char=None)) is None


# ------------------------------------- dos atajos, pulsación y suelta ----

class TestMacHotkeys:
    def press(self, hk, name):
        FakeListener.instances[-1].on_press(special(name))

    def release(self, hk, name):
        FakeListener.instances[-1].on_release(special(name))

    def test_atajo_de_dictado_pulsar_y_soltar(self):
        hk, calls = make_mac_service()
        hk.start()
        self.press(hk, "ctrl")
        self.press(hk, "cmd")
        assert calls == ["dict-on"]
        assert hk.get_active_mode() == "hold"
        self.release(hk, "cmd")
        assert calls == ["dict-on", "dict-off"]
        assert hk.get_active_mode() is None

    def test_atajo_de_conversacion_pulsar_y_soltar(self):
        hk, calls = make_mac_service()
        hk.start()
        self.press(hk, "alt")
        self.press(hk, "cmd_r")
        assert calls == ["conv-on"]
        assert hk.get_active_mode() == "conversation"
        self.release(hk, "alt")
        assert calls == ["conv-on", "conv-off"]

    def test_conversacion_no_dispara_dictado_ni_al_reves(self):
        hk, calls = make_mac_service()
        hk.start()
        self.press(hk, "alt")
        self.press(hk, "cmd")
        self.press(hk, "ctrl")  # ctrl+cmd mientras habla: no entra el dictado
        self.release(hk, "ctrl")
        self.release(hk, "alt")
        self.release(hk, "cmd")
        assert calls == ["conv-on", "conv-off"]

    def test_autorrepeticion_no_reactiva(self):
        # macOS repite el evento de pulsación mientras la tecla sigue abajo.
        hk, calls = make_mac_service()
        hk.configure(hold_enabled=False, toggle_enabled=True,
                     conversation_enabled=False)
        hk.start()
        self.press(hk, "ctrl")
        self.press(hk, "shift")
        self.press(hk, "cmd")
        self.press(hk, "cmd")  # repetición
        self.press(hk, "cmd")  # repetición
        assert calls == ["dict-on"]
        assert hk.get_active_mode() == "toggle"

    def test_estado_ok_con_permiso(self):
        hk, _ = make_mac_service()
        hk.start()
        status = hk.get_status()
        assert status["available"] is True
        assert status["code"] == "ok"


# ----------------------------------------------- permiso de Accesibilidad ----

class TestAccessibility:
    def test_sin_permiso_no_arranca_y_explica_los_pasos(self):
        hk, calls = make_mac_service(trusted=False)
        hk.start()
        assert FakeListener.instances == []  # no se queda escuchando a ciegas
        status = hk.get_status()
        assert status["available"] is False
        assert status["code"] == "no_accessibility"
        assert status["message"] == ACCESSIBILITY_MESSAGE
        assert ("Ajustes del Sistema > Privacidad y seguridad > Accesibilidad"
                in status["message"])
        assert "vuelve a abrir" in status["message"]

    def test_sin_permiso_lo_registra_en_el_log(self, monkeypatch):
        warnings = []
        monkeypatch.setattr(hotkey_macos.log, "warning",
                            lambda msg, **kw: warnings.append(msg))
        hk, _ = make_mac_service(trusted=False)
        hk.start()
        assert any("Accessibility" in w for w in warnings)

    def test_oyente_que_muere_al_arrancar_no_falla_en_silencio(self):
        # pynput devuelve sin error si macOS no le deja crear el event tap.
        hk, _ = make_mac_service(trusted=True, alive=False)
        hk.start()
        status = hk.get_status()
        assert status["available"] is False
        assert status["code"] == "listener_failed"
        assert "Monitorización de entrada" in status["message"]

    def test_sin_pynput_ni_pyobjc_lo_dice(self):
        FakeListener.instances = []
        hk = HotkeyService(backend="macos")

        def missing(*_a, **_kw):
            raise ImportError("No module named 'pynput'")

        hk._mac_backend = MacHotkeyBackend(hk, listener_factory=missing,
                                           ax_check=lambda: True)
        hk.start()
        status = hk.get_status()
        assert status["available"] is False
        assert status["code"] == "backend_unavailable"
        assert "pynput" in status["message"]

    def test_comprobacion_de_accesibilidad_sin_pyobjc_es_desconocida(
            self, monkeypatch):
        # Sin pyobjc no se sabe; no se acusa al permiso. pynput fallará al
        # importarse y el estado será backend_unavailable.
        import builtins
        real_import = builtins.__import__

        def fake_import(name, *args, **kwargs):
            if name in ("ApplicationServices", "HIServices"):
                raise ImportError(name)
            return real_import(name, *args, **kwargs)

        monkeypatch.setattr(builtins, "__import__", fake_import)
        assert hotkey_macos.default_accessibility_check() is None

    def test_permiso_desconocido_arranca_el_oyente(self):
        hk, _ = make_mac_service(trusted=None)
        hk.start()
        assert FakeListener.instances and FakeListener.instances[0].started
        assert hk.get_status()["available"] is True
