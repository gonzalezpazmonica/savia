"""SE-537 S2, revisión #1682 P2-1 — el hijo de voz carga solo lo que usa.

El hijo `spawn` de `TtsWorkerProcess` vuelve a importar
`services.conversation.tts_worker`. Si eso arrastra el paquete `services`
entero (faster_whisper/ctranslate2, atajos, portapapeles, audio de
grabación), cada arranque del hijo tarda segundos de más y la primera frase
se retrasa. Se mide en un intérprete nuevo, como el del hijo.
"""

import json
import subprocess
import sys
from pathlib import Path

SRC = Path(__file__).resolve().parents[1]

HEAVY = (
    "faster_whisper",
    "ctranslate2",
    "pynput",
    "services.transcription",
    "services.hotkey",
    "services.audio",
    "services.clipboard",
)


def _modules_after(statement: str) -> set[str]:
    code = (
        "import json, sys\n"
        f"{statement}\n"
        "print(json.dumps(sorted(sys.modules)))\n"
    )
    out = subprocess.run(
        [sys.executable, "-c", code],
        cwd=SRC,
        capture_output=True,
        text=True,
        check=True,
        timeout=120,
    )
    return set(json.loads(out.stdout.strip().splitlines()[-1]))


def test_voice_child_import_does_not_load_transcription_or_hotkeys():
    loaded = _modules_after("import services.conversation.tts_worker")
    assert "services.conversation.tts_worker" in loaded
    assert sorted(m for m in HEAVY if m in loaded) == []


def test_services_package_still_exposes_its_classes():
    # Los nombres de `services/__init__.py` siguen disponibles bajo demanda.
    loaded = _modules_after(
        "import services\n"
        "assert 'services.transcription' not in sys.modules\n"
        "from services import TranscriptionService, SettingsService, HotkeyService\n"
        "from services import DatabaseService, AudioService, ClipboardService\n"
        "assert TranscriptionService.__module__ == 'services.transcription'\n"
        "assert set(services.__all__) == {'DatabaseService', 'SettingsService', 'AudioService',"
        " 'TranscriptionService', 'HotkeyService', 'ClipboardService'}"
    )
    assert "services.transcription" in loaded
