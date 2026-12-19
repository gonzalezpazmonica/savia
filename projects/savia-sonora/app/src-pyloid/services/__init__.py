"""Servicios de Sonora, con import perezoso (SE-537, revisión #1682 P2-1).

Importar un submódulo (`services.conversation.tts_worker`, el hijo `spawn`
de la voz) no debe arrastrar faster_whisper, los atajos ni el portapapeles.
Las clases se cargan la primera vez que se piden: `from services import X`.
"""

from importlib import import_module

_EXPORTS = {
    "DatabaseService": ".database",
    "SettingsService": ".settings",
    "AudioService": ".audio",
    "TranscriptionService": ".transcription",
    "HotkeyService": ".hotkey",
    "ClipboardService": ".clipboard",
}

__all__ = list(_EXPORTS)


def __getattr__(name):
    module = _EXPORTS.get(name)
    if module is None:
        raise AttributeError(f"module {__name__!r} has no attribute {name!r}")
    value = getattr(import_module(module, __name__), name)
    globals()[name] = value
    return value


def __dir__():
    return sorted(set(globals()) | set(__all__))
