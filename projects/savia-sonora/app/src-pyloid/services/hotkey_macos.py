"""Backend de atajos globales para macOS (SE-537, pregunta abierta 3).

Usa pynput (dependencia directa en pyproject), que en macOS escucha con un
event tap de Quartz mediante pyobjc (pyobjc-framework-quartz y
-applicationservices, fijadas en uv.lock como dependencias de pynput en
darwin). No se añade ninguna dependencia.

macOS solo entrega las teclas a un proceso de confianza para Accesibilidad.
Sin ese permiso pynput arranca sin error y no recibe nada; aquí se comprueba
antes y, si falta, el estado lo dice con los pasos en vez de fallar en
silencio.

El backend solo traduce teclas a nombres canónicos de `hotkey.py`
('ctrl', 'alt', 'shift', 'win' = Comando, letras…) y llama a
`HotkeyService._press_key` / `_release_key`: la lógica de los atajos
(dictado, conversación, arbitraje) es la misma que en Linux.
"""

from typing import Callable, Optional

from services.logger import get_logger

log = get_logger("hotkey.macos")

ACCESSIBILITY_MESSAGE = (
    "macOS no deja a Savia Sonora leer el teclado, así que los atajos "
    "globales están desactivados. Abre Ajustes del Sistema > Privacidad y "
    "seguridad > Accesibilidad, activa Savia Sonora (o la app desde la que "
    "la arrancas, por ejemplo Terminal) y vuelve a abrir Sonora."
)

LISTENER_FAILED_MESSAGE = (
    "macOS no ha dejado a Savia Sonora escuchar el teclado. Revisa en "
    "Ajustes del Sistema > Privacidad y seguridad que Savia Sonora (o la app "
    "desde la que la arrancas, por ejemplo Terminal) esté activada en "
    "Accesibilidad y en Monitorización de entrada, y vuelve a abrir Sonora."
)

BACKEND_UNAVAILABLE_MESSAGE = (
    "Faltan los componentes de teclado para macOS (pynput y pyobjc), así que "
    "los atajos globales están desactivados. Reinstala las dependencias de "
    "Sonora con «pnpm run setup»."
)

# pynput.keyboard.Key.<name> → nombre canónico.
_SPECIAL_KEYS = {
    "cmd": "win", "cmd_l": "win", "cmd_r": "win",
    "ctrl": "ctrl", "ctrl_l": "ctrl", "ctrl_r": "ctrl",
    "alt": "alt", "alt_l": "alt", "alt_r": "alt", "alt_gr": "alt",
    "shift": "shift", "shift_l": "shift", "shift_r": "shift",
    "space": "space", "enter": "enter", "tab": "tab", "esc": "esc",
    "backspace": "backspace", "delete": "delete",
    "up": "up", "down": "down", "left": "left", "right": "right",
}
_SPECIAL_KEYS.update({f"f{i}": f"f{i}" for i in range(1, 13)})

# Códigos virtuales ANSI de macOS (HIToolbox/Events.h, kVK_ANSI_*). Se usan
# cuando Option o Control cambian el carácter (Option+R = «®»).
_VK_TO_NAME = {
    0x00: "a", 0x01: "s", 0x02: "d", 0x03: "f", 0x04: "h", 0x05: "g",
    0x06: "z", 0x07: "x", 0x08: "c", 0x09: "v", 0x0B: "b", 0x0C: "q",
    0x0D: "w", 0x0E: "e", 0x0F: "r", 0x10: "y", 0x11: "t", 0x12: "1",
    0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x19: "9",
    0x1A: "7", 0x1C: "8", 0x1D: "0", 0x1F: "o", 0x20: "u", 0x22: "i",
    0x23: "p", 0x25: "l", 0x26: "j", 0x28: "k", 0x2D: "n", 0x2E: "m",
    0x31: "space",
}


def key_to_name(key) -> Optional[str]:
    """Traduce una tecla de pynput (Key o KeyCode) al nombre canónico."""
    special = getattr(key, "name", None)
    if special is not None:
        return _SPECIAL_KEYS.get(special)
    char = getattr(key, "char", None)
    if char == " ":
        return "space"
    if char and len(char) == 1 and char.isascii() and char.isalnum():
        return char.lower()
    vk = getattr(key, "vk", None)
    if vk is not None:
        return _VK_TO_NAME.get(vk)
    return None


def default_accessibility_check() -> Optional[bool]:
    """True/False si macOS confía en el proceso; None si no se puede saber.

    Con prompt: la primera vez macOS muestra su diálogo para abrir Ajustes.
    """
    try:
        import ApplicationServices as ax
    except ImportError:
        try:
            import HIServices as ax
        except ImportError:
            return None
    try:
        with_options = getattr(ax, "AXIsProcessTrustedWithOptions", None)
        prompt_key = getattr(ax, "kAXTrustedCheckOptionPrompt", None)
        if with_options is not None and prompt_key is not None:
            return bool(with_options({prompt_key: True}))
        return bool(ax.AXIsProcessTrusted())
    except Exception as e:  # pyobjc presente pero la llamada falla
        log.warning("Accessibility check failed", error=str(e))
        return None


def _default_listener_factory(on_press, on_release):
    from pynput import keyboard
    return keyboard.Listener(on_press=on_press, on_release=on_release)


def _status(available: bool, code: str, message: str = "") -> dict:
    return {"available": available, "code": code, "message": message,
            "device_count": 1 if available else 0}


class MacHotkeyBackend:
    """Oyente de teclado de macOS detrás de la interfaz de HotkeyService."""

    def __init__(
        self,
        service,
        listener_factory: Optional[Callable] = None,
        ax_check: Optional[Callable[[], Optional[bool]]] = None,
    ):
        self._service = service
        self._listener_factory = listener_factory or _default_listener_factory
        self._ax_check = ax_check or default_accessibility_check
        self._listener = None

    def _on_press(self, key):
        name = key_to_name(key)
        if name:
            self._service._press_key(name)

    def _on_release(self, key):
        name = key_to_name(key)
        if name:
            self._service._release_key(name)

    def start(self) -> dict:
        """Arranca el oyente. Devuelve el estado para la interfaz."""
        if self._ax_check() is False:
            log.warning("macOS Accessibility permission missing; "
                        "global hotkeys disabled")
            return _status(False, "no_accessibility", ACCESSIBILITY_MESSAGE)
        try:
            listener = self._listener_factory(self._on_press, self._on_release)
            listener.start()
            listener.wait()
        except ImportError as e:
            log.error("macOS keyboard backend unavailable", error=str(e))
            return _status(False, "backend_unavailable",
                           BACKEND_UNAVAILABLE_MESSAGE)
        except Exception as e:
            log.error("macOS keyboard listener failed to start", error=str(e))
            return _status(False, "listener_failed", LISTENER_FAILED_MESSAGE)
        # pynput termina el hilo sin error si macOS niega el event tap.
        join = getattr(listener, "join", None)
        if join is not None:
            join(0.2)
        if not listener.is_alive():
            log.error("macOS keyboard listener exited right after start")
            return _status(False, "listener_failed", LISTENER_FAILED_MESSAGE)
        self._listener = listener
        log.info("macOS keyboard listener started")
        return _status(True, "ok")

    def stop(self):
        if self._listener is not None:
            try:
                self._listener.stop()
            except Exception as e:
                log.warning("Failed to stop macOS listener", error=str(e))
            self._listener = None
