"""Pruebas cruzadas de alcance de excepciones OSV por paquete y versión."""
from __future__ import annotations

import importlib.util
import json
from datetime import date
from pathlib import Path

import pytest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "osv-lockfile-audit.py"
SPEC = importlib.util.spec_from_file_location("osv_lockfile_audit_codex", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
osv = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(osv)

TODAY = date(2026, 12, 15)
LOCK = "projects/savia-sonora/app/uv.lock"
ADVISORY = "GHSA-8w9h-qcf8-jg86"


def report(*packages: str, lockfiles: tuple[str, ...] = (LOCK,)) -> dict:
    return {
        "advisories": [{
            "id": ADVISORY,
            "ids": [ADVISORY],
            "aliases": [],
            "severity": "high",
            "cvss": 7.5,
            "packages": list(packages),
            "lockfiles": list(lockfiles),
        }],
        "lockfiles": [{"path": path, "unpinned": []} for path in lockfiles],
    }


def exception(*, package: str = "orjson", version: str = "3.11.9",
              ecosystem: str = "PyPI", lockfiles: tuple[str, ...] = (LOCK,),
              caduca: date = date(2026, 12, 18)) -> dict:
    return {
        "id": ADVISORY,
        "motivo": "pendiente de subida: excepción temporal de prueba",
        "caduca": caduca,
        "lockfiles": list(lockfiles),
        "ecosystem": ecosystem,
        "package": package,
        "version": version,
    }


def gate(packages: tuple[str, ...], exc: dict, lockfiles: tuple[str, ...] = (LOCK,)) -> dict:
    return osv.apply_gate(report(*packages, lockfiles=lockfiles), [exc], "high", TODAY)


def test_excepcion_no_cubre_otra_version_del_mismo_paquete():
    result = gate(("PyPI:orjson@3.11.10",), exception())

    assert result["result"] == "bloquea"
    assert result["blocking"] and result["blocking"][0]["id"] == ADVISORY
    assert result["excepted"] == []


def test_excepcion_no_cubre_otro_paquete():
    result = gate(("PyPI:otro-paquete@3.11.9",), exception())

    assert result["result"] == "bloquea"
    assert result["blocking"] and result["blocking"][0]["id"] == ADVISORY
    assert result["excepted"] == []


def test_aviso_con_varios_paquetes_bloquea_si_solo_uno_coincide():
    result = gate(("PyPI:orjson@3.11.9", "PyPI:otro-paquete@1.0.0"), exception())

    assert result["result"] == "bloquea"
    assert result["blocking"] and result["blocking"][0]["id"] == ADVISORY
    assert result["excepted"] == []


def test_excepcion_de_otro_lockfile_bloquea():
    other_lock = "projects/otra-app/uv.lock"
    result = gate(("PyPI:orjson@3.11.9",), exception(lockfiles=(other_lock,)))

    assert result["result"] == "bloquea"
    assert result["blocking"] and result["blocking"][0]["id"] == ADVISORY
    assert result["excepted"] == []


def test_excepcion_caducada_bloquea():
    result = gate(("PyPI:orjson@3.11.9",), exception(caduca=date(2026, 12, 14)))

    assert result["result"] == "bloquea"
    assert result["blocking"] and result["blocking"][0]["id"] == ADVISORY
    assert result["excepted"] == []
    assert result["expired"]


def test_carga_rechaza_excepcion_sin_paquete_o_version(monkeypatch):
    entry = {
        "id": ADVISORY,
        "motivo": "pendiente de subida: excepción incompleta",
        "caduca": "2026-12-18",
        "lockfiles": [LOCK],
    }
    monkeypatch.setattr(Path, "read_text", lambda self, **kwargs: json.dumps({"exceptions": [entry]}))

    with pytest.raises(osv.AuditError):
        osv.load_baseline(Path("baseline-de-prueba.json"), today=TODAY, root=Path.cwd())


def test_excepcion_de_orjson_3119_cargada_cubre_el_lockfile_legitimo(tmp_path):
    # Línea base de prueba: la versionada ya no lleva la excepción de orjson (se subió la versión).
    root = Path(__file__).resolve().parents[1]
    baseline = tmp_path / "osv-baseline.json"
    entry = exception()
    entry["caduca"] = entry["caduca"].isoformat()
    baseline.write_text(json.dumps({"version": 1, "exceptions": [entry]}), encoding="utf-8")
    exceptions = osv.load_baseline(baseline, today=TODAY, root=root)
    result = osv.apply_gate(
        report("PyPI:orjson@3.11.9"), exceptions, "high", TODAY,
    )

    assert result["result"] == "pasa"
    assert result["blocking"] == []
    assert len(result["excepted"]) == 1
    assert result["excepted"][0]["id"] == ADVISORY
