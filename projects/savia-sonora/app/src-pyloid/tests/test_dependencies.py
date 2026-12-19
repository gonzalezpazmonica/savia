"""SE-537 S2: la voz de Savia se instala con la app.

`speech_engine.KokoroEngine.load` importa `kokoro`. Si no está declarado, una
instalación limpia (el Mac) no tiene voz y Sonora dice «no tengo voz». La
dependencia va fijada en `pyproject.toml` y resuelta en `uv.lock`.
"""
import re
import tomllib
from pathlib import Path

APP = Path(__file__).resolve().parents[2]


def _kokoro_requirement() -> str:
    data = tomllib.loads((APP / "pyproject.toml").read_text(encoding="utf-8"))
    deps = data["project"]["dependencies"]
    found = [d for d in deps if re.match(r"kokoro\b", d.strip(), re.I)]
    assert len(found) == 1, found
    return found[0]


def test_kokoro_is_declared_and_pinned():
    req = _kokoro_requirement()
    assert re.match(r"kokoro==\d+\.\d+\.\d+", req.replace(" ", "")), req


def test_kokoro_is_resolved_in_the_lock_at_the_pinned_version():
    pin = re.search(r"==\s*([\d.]+)", _kokoro_requirement()).group(1)
    lock = (APP / "uv.lock").read_text(encoding="utf-8")
    assert f'[[package]]\nname = "kokoro"\nversion = "{pin}"' in lock
    root = lock.split('[[package]]\nname = "savia-transcriptor"', 1)[1].split("[[package]]", 1)[0]
    assert '{ name = "kokoro"' in root, "kokoro no cuelga de la app en uv.lock"
