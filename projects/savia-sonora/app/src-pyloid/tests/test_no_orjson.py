"""Sonora arranca e importa pyloid sin orjson.

pyloid 0.27.2 importa `pickledb` al cargar (`pyloid.store`), y pickledb arrastra
`orjson`, con avisos OSV sin versión corregida. Sonora no usa `Pyloid.store()`:
`pickledb` se sustituye por el shim local `vendor/pickledb-shim`, sin
dependencias. Si alguien empieza a usar `store()`, falla con un error claro.
"""
import re
import subprocess
import sys
import tomllib
from pathlib import Path

APP = Path(__file__).resolve().parents[2]
SRC = APP / "src-pyloid"

# Bloquea orjson como si no estuviera instalado y ejecuta `code`.
_PRELUDE = (
    "import sys\n"
    "class _Block:\n"
    "    def find_spec(self, name, path=None, target=None):\n"
    "        if name == 'orjson' or name.startswith('orjson.'):\n"
    "            raise ModuleNotFoundError(\"No module named 'orjson'\")\n"
    "sys.meta_path.insert(0, _Block())\n"
)


def _run(code: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, "-I", "-c", _PRELUDE + code],
        capture_output=True, text=True, timeout=120,
        env={"QT_QPA_PLATFORM": "offscreen", "PATH": ""},
    )


def test_pyloid_imports_without_orjson():
    r = _run("from pyloid import Pyloid\nassert 'orjson' not in sys.modules\n")
    assert r.returncode == 0, r.stderr


def test_store_fails_loudly_not_silently():
    r = _run(
        "from pyloid.store import Store\n"
        "try:\n"
        "    Store('/tmp/sonora-no-store/x.json')\n"
        "except RuntimeError as e:\n"
        "    assert 'Pyloid.store()' in str(e), e\n"
        "else:\n"
        "    raise SystemExit('Store() no falló')\n"
    )
    assert r.returncode == 0, r.stderr


def test_sonora_does_not_use_pyloid_store():
    """Si esto falla, el shim no basta: hay que decidir otra opción."""
    offenders = []
    for py in SRC.rglob("*.py"):
        if "tests" in py.relative_to(SRC).parts:
            continue
        text = py.read_text(encoding="utf-8")
        if re.search(r"pyloid\.store|\bapp\.store\(", text):
            offenders.append(str(py.relative_to(APP)))
    assert not offenders, offenders


def test_lock_has_no_orjson_and_pickledb_is_the_shim():
    lock = (APP / "uv.lock").read_text(encoding="utf-8")
    assert 'name = "orjson"' not in lock
    assert re.search(
        r'name = "pickledb"\nversion = "[^"]*"\nsource = \{ directory = "vendor/pickledb-shim" \}',
        lock,
    )


def test_pyproject_overrides_pickledb_to_the_local_shim():
    cfg = tomllib.loads((APP / "pyproject.toml").read_text(encoding="utf-8"))["tool"]["uv"]
    assert "pickledb" in cfg["override-dependencies"]
    assert cfg["sources"]["pickledb"] == {"path": "vendor/pickledb-shim"}
    shim = tomllib.loads((APP / "vendor/pickledb-shim/pyproject.toml").read_text(encoding="utf-8"))
    assert shim["project"]["dependencies"] == []
