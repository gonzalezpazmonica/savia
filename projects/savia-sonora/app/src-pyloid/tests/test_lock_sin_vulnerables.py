"""El uv.lock no puede traer versiones con avisos conocidos (Trivy, 2026-12-05).

Los arreglos de filelock (>=4.2.1) y pillow (>=13.0.0) exigen Python >=3.11;
mientras `requires-python` admitiera 3.10, uv resolvia una rama 3.10 con
filelock 4.1.0 y pillow 12.3.0 vulnerables.
"""

import tomllib
from pathlib import Path

APP = Path(__file__).resolve().parents[2]

# (paquete, primera version sin avisos conocidos segun Trivy)
MINIMAS = {"filelock": (4, 2, 1), "pillow": (13, 0, 0)}


def _version(texto: str) -> tuple[int, ...]:
    return tuple(int(p) for p in texto.split(".")[:3])


def test_requires_python_excluye_3_10():
    py = tomllib.loads((APP / "pyproject.toml").read_text(encoding="utf-8"))
    assert py["project"]["requires-python"].startswith(">=3.11")


def test_lock_no_tiene_filelock_ni_pillow_vulnerables():
    lock = tomllib.loads((APP / "uv.lock").read_text(encoding="utf-8"))
    malos = [
        f"{p['name']} {p['version']}"
        for p in lock["package"]
        if p["name"] in MINIMAS and _version(p["version"]) < MINIMAS[p["name"]]
    ]
    assert not malos, malos


def test_lock_sin_rama_python_3_10():
    texto = (APP / "uv.lock").read_text(encoding="utf-8")
    assert "python_full_version < '3.11'" not in texto
