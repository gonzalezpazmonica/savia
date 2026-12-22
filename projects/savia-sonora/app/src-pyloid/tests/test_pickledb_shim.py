"""Contrato del shim local de pickledb (vendor/pickledb-shim).

pyloid importa ``pickledb`` al arrancar y el paquete real arrastra ``orjson``,
con avisos OSV sin versión corregida. El shim cubre lo que ``pyloid.store``
usa (``PickleDB``: get, set, remove, all, purge, save) más ``load``, sin el
cual lo ya guardado no se podría leer.

Las mismas aserciones valen para las dos implementaciones. Contra el paquete
real (fuera del proyecto, que ya no lo instala):

    SONORA_PICKLEDB_REAL=1 uv run --no-project --with pickledb==1.6 \\
        --with pytest pytest src-pyloid/tests/test_pickledb_shim.py
"""
import json
import os
import secrets
import subprocess
import sys
import tomllib
from pathlib import Path

import pytest

APP = Path(__file__).resolve().parents[2]
SHIM_SRC = APP / "vendor" / "pickledb-shim" / "src"
REAL = os.environ.get("SONORA_PICKLEDB_REAL") == "1"

if not REAL:
    sys.path.insert(0, str(SHIM_SRC))

import pickledb  # noqa: E402

# Escrito por pickledb 1.6 (orjson): compacto, UTF-8 sin escapar, sin salto
# de línea final. Es el formato de cualquier fichero ya guardado.
SAVED = (
    '{"texto":"añadir 🎙","n":42,"r":1.5,"si":true,"nada":null,'
    '"lista":[1,"dos",{"tres":3}],"obj":{"a":{"b":[]}},"7":"clave entera"}'
).encode("utf-8")


@pytest.fixture
def path(tmp_path):
    return tmp_path / "store.json"


def db_at(path):
    return pickledb.PickleDB(str(path))


def test_implementation_under_test():
    assert Path(pickledb.__file__).is_relative_to(SHIM_SRC) is not REAL


# --- lectura ---------------------------------------------------------------

def test_reads_data_saved_by_the_real_pickledb(path):
    path.write_bytes(SAVED)
    db = db_at(path)
    db.load()
    assert db.all() == ["texto", "n", "r", "si", "nada", "lista", "obj", "7"]
    assert db.get("texto") == "añadir 🎙"
    assert db.get("lista") == [1, "dos", {"tres": 3}]
    assert db.get(7) == "clave entera"
    assert db.get("nada", "x") is None
    assert db.get("no-está") is None
    assert db.get("no-está", "x") == "x"


def test_constructor_does_not_read_the_file(path):
    path.write_bytes(SAVED)
    assert db_at(path).all() == []
    assert path.read_bytes() == SAVED


@pytest.mark.parametrize("content", [None, b""])
def test_missing_or_empty_file_loads_as_empty(path, content):
    if content is not None:
        path.write_bytes(content)
    db = db_at(path)
    db.set("previo", 1)
    db.load()
    assert db.all() == []


def test_home_is_expanded(monkeypatch, tmp_path):
    monkeypatch.setenv("HOME", str(tmp_path))
    assert db_at("~/s.json").location == str(tmp_path / "s.json")


# --- escritura -------------------------------------------------------------

def test_saves_the_same_bytes_as_the_real_pickledb(path):
    db = db_at(path)
    for key, value in json.loads(SAVED).items():
        assert db.set(key, value) is True
    assert db.save() is True
    assert path.read_bytes() == SAVED
    assert not Path(f"{path}.tmp").exists()


def test_set_and_remove_do_not_touch_disk_until_save(path):
    path.write_bytes(SAVED)
    db = db_at(path)
    db.load()
    db.set("nueva", 1)
    db.remove("n")
    assert path.read_bytes() == SAVED


def test_remove_all_purge(path):
    db = db_at(path)
    db.set(1, "a")
    db.set("vacía", None)
    assert db.all() == ["1", "vacía"]
    assert db.remove(1) is True
    assert db.remove(1) is False
    assert db.remove("vacía") is False  # como el real: valor None
    assert db.all() == []
    db.set("k", 1)
    assert db.purge() is True
    assert db.all() == []


def test_non_finite_floats_are_saved_as_null(path):
    db = db_at(path)
    db.set("k", [float("nan"), float("inf"), float("-inf"), (1, 2)])
    db.save()
    assert path.read_bytes() == b'{"k":[null,null,null,[1,2]]}'


@pytest.mark.parametrize("bad", [
    object(), {1, 2}, b"bytes", {1: "clave no str"}, 2**64, -(2**63) - 1,
    "sustituto suelto \ud800",
])
def test_unserializable_value_raises_and_keeps_the_file(path, bad):
    path.write_bytes(SAVED)
    db = db_at(path)
    db.load()
    assert db.set("malo", bad) is True
    with pytest.raises(TypeError):
        db.save()
    assert path.read_bytes() == SAVED


# --- fichero corrupto ------------------------------------------------------

@pytest.mark.parametrize("content", [
    SAVED[:-10],                  # truncado
    b"no es json",
    b'{"a":1}basura',
    b'{"a":NaN}',
    b'{"a":-Infinity}',
    b'\xef\xbb\xbf{"a":1}',       # BOM
    b'{"a":"\xff"}',              # no es UTF-8
    '{"a":1}'.encode("utf-16"),
    b"   ",
])
def test_corrupt_file_raises_and_changes_nothing(path, content):
    path.write_bytes(content)
    db = db_at(path)
    db.set("en-memoria", 1)
    with pytest.raises(json.JSONDecodeError):
        db.load()
    assert db.all() == ["en-memoria"]
    assert path.read_bytes() == content


# --- escritura interrumpida ------------------------------------------------

def test_interrupted_replace_keeps_the_previous_file(path, monkeypatch):
    path.write_bytes(SAVED)
    db = db_at(path)
    db.load()
    db.set("nueva", 1)

    def boom(*_a, **_k):
        raise OSError("corte")

    monkeypatch.setattr(os, "replace", boom)
    with pytest.raises(OSError):
        db.save()
    assert path.read_bytes() == SAVED


def test_partial_tmp_left_behind_is_ignored_and_overwritten(path):
    path.write_bytes(SAVED)
    tmp = Path(f"{path}.tmp")
    tmp.write_bytes(SAVED[:20])
    db = db_at(path)
    db.load()
    assert db.get("n") == 42
    db.save()
    assert path.read_bytes() == SAVED
    assert not tmp.exists()


# --- temporal seguro -------------------------------------------------------

def symlink_to_victim(link, tmp_path):
    victim = tmp_path / "victima.txt"
    victim.write_bytes(b"intacto")
    try:
        Path(link).symlink_to(victim)
    except OSError:
        pytest.skip("el sistema no permite crear enlaces simbólicos")
    return victim


@pytest.mark.skipif(REAL, reason="el real sigue el enlace: divergencia asumida")
class TestSafeTemp:
    def test_symlink_at_the_tmp_path_is_not_followed(self, path, tmp_path):
        victim = symlink_to_victim(f"{path}.tmp", tmp_path)
        db = db_at(path)
        db.set("k", 1)
        assert db.save() is True
        assert victim.read_bytes() == b"intacto"
        assert not path.is_symlink()
        assert path.read_bytes() == b'{"k":1}'

    def test_existing_temp_is_never_opened(self, path, tmp_path, monkeypatch):
        monkeypatch.setattr(secrets, "token_hex", lambda *_a: "fijo")
        planted = Path(f"{path}.fijo.tmp")
        victim = symlink_to_victim(planted, tmp_path)
        path.write_bytes(SAVED)
        db = db_at(path)
        db.set("k", 1)
        with pytest.raises(FileExistsError):
            db.save()
        assert victim.read_bytes() == b"intacto"
        assert path.read_bytes() == SAVED
        assert planted.is_symlink()  # no es nuestro: no se borra

    def test_failed_save_leaves_no_temp_behind(self, path, tmp_path, monkeypatch):
        def boom(*_a, **_k):
            raise OSError("corte")

        monkeypatch.setattr(os, "replace", boom)
        db = db_at(path)
        db.set("k", 1)
        with pytest.raises(OSError, match="corte"):
            db.save()
        assert list(tmp_path.iterdir()) == []


# --- integración con pyloid y el lockfile ----------------------------------

@pytest.mark.skipif(REAL, reason="propio del shim instalado en el proyecto")
class TestInstalled:
    def test_pyloid_store_round_trip_without_orjson(self, tmp_path):
        code = (
            "import sys\n"
            "class Block:\n"
            "    def find_spec(self, name, path=None, target=None):\n"
            "        if name.split('.')[0] == 'orjson':\n"
            "            raise ModuleNotFoundError(name)\n"
            "sys.meta_path.insert(0, Block())\n"
            "from pyloid.store import Store\n"
            "s = Store(sys.argv[1])\n"
            "assert s.set('k', {'v': 1}) is True\n"
            "assert s.get('k') == {'v': 1}\n"
            "assert s.get('no', 'x') == 'x'\n"
            "assert s.all() == ['k']\n"
            "assert s.save() is True\n"
            "s.db.load()\n"
            "assert s.remove('k') is True\n"
            "assert s.purge() is True\n"
        )
        r = subprocess.run(
            [sys.executable, "-I", "-c", code, str(tmp_path / "d" / "s.json")],
            capture_output=True, text=True, timeout=120,
            env={"QT_QPA_PLATFORM": "offscreen", "PATH": ""},
        )
        assert r.returncode == 0, r.stderr
        assert (tmp_path / "d" / "s.json").read_bytes() == b'{"k":{"v":1}}'

    def test_lock_has_no_orjson_and_pickledb_is_the_shim(self):
        lock = tomllib.loads((APP / "uv.lock").read_text(encoding="utf-8"))
        packages = {p["name"]: p for p in lock["package"]}
        assert "orjson" not in packages
        assert packages["pickledb"]["source"] == {"directory": "vendor/pickledb-shim"}
        assert not packages["pickledb"].get("dependencies")
