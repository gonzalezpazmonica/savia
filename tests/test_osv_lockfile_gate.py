"""SE-466 S3: gate de scripts/osv-lockfile-audit.py (--fail-on, --baseline), offline."""
import importlib.util
import json
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "osv-lockfile-audit.py"
spec = importlib.util.spec_from_file_location("osv_audit_gate", SCRIPT)
osv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(osv)

V3_CRITICAL = "CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H"  # 9.8
V3_HIGH = "CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:N/A:N"  # 7.5
TODAY = "2026-11-28"


def vuln(vid, aliases=(), score=None, label=None):
    v = {"id": vid, "aliases": list(aliases)}
    if score:
        v["severity"] = [{"type": "CVSS_V3", "score": score}]
    if label:
        v["database_specific"] = {"severity": label}
    return v


@pytest.fixture
def repo(tmp_path):
    (tmp_path / "requirements.txt").write_text("pillow==9.0.0\n")
    return tmp_path


def offline(tmp_path, ids, vulns):
    p = tmp_path / "off.json"
    p.write_text(json.dumps({"batch": {"results": [{"vulns": [{"id": i} for i in ids]}]}, "vulns": vulns}))
    return p


def baseline(tmp_path, exceptions):
    p = tmp_path / "baseline.json"
    p.write_text(json.dumps({"version": 1, "exceptions": exceptions}))
    return p


def gate(repo, off, *extra, fmt="json"):
    return osv.main(["--root", str(repo), "--lockfile", "requirements.txt", "--offline", str(off),
                     "--format", fmt, "--fail-on", "high", "--today", TODAY, *extra])


HIGH = {"GHSA-aaaa-bbbb-cccc": vuln("GHSA-aaaa-bbbb-cccc", ["PYSEC-2022-1"], V3_HIGH)}


def test_ac3_aviso_alto_fuera_de_la_base_bloquea(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, []))) == 1
    rep = json.loads(capsys.readouterr().out)
    assert rep["gate"]["result"] == "bloquea"
    assert [b["id"] for b in rep["gate"]["blocking"]] == ["GHSA-aaaa-bbbb-cccc"]


def test_ac3_el_mismo_aviso_con_excepcion_vigente_pasa(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: solo tests",
                                "caduca": "2027-01-31"}])
    assert gate(repo, off, "--baseline", str(base)) == 0
    rep = json.loads(capsys.readouterr().out)
    assert rep["gate"]["result"] == "pasa"
    assert [e["id"] for e in rep["gate"]["excepted"]] == ["GHSA-aaaa-bbbb-cccc"]


def test_excepcion_por_alias_cubre_el_aviso(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "PYSEC-2022-1", "motivo": "sin versión corregida", "caduca": "2027-01-31"}])
    assert gate(repo, off, "--baseline", str(base)) == 0


def test_ac3_aviso_sin_severidad_fuera_de_la_base_bloquea(repo, tmp_path):
    off = offline(tmp_path, ["RUSTSEC-2024-0001"], {"RUSTSEC-2024-0001": vuln("RUSTSEC-2024-0001")})
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, []))) == 1


def test_critico_bloquea_y_moderado_no(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-1111-1111-1111"], {"GHSA-1111-1111-1111": vuln("GHSA-1111-1111-1111", score=V3_CRITICAL)})
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, []))) == 1
    off = offline(tmp_path, ["GHSA-2222-2222-2222"], {"GHSA-2222-2222-2222": vuln("GHSA-2222-2222-2222", label="MODERATE")})
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, []))) == 0


def test_excepcion_caducada_vuelve_a_bloquear(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable", "caduca": "2026-11-27"}])
    assert gate(repo, off, "--baseline", str(base)) == 1
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["expired"]] == ["GHSA-aaaa-bbbb-cccc"]
    assert [b["id"] for b in rep["gate"]["blocking"]] == ["GHSA-aaaa-bbbb-cccc"]


def test_excepcion_que_caduca_hoy_sigue_vigente(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable", "caduca": TODAY}])
    assert gate(repo, off, "--baseline", str(base)) == 0


@pytest.mark.parametrize("entry", [
    {"id": "GHSA-aaaa-bbbb-cccc", "caduca": "2027-01-31"},                      # sin motivo
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "   ", "caduca": "2027-01-31"},     # motivo vacío
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "x"},                               # sin caducidad
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "x", "caduca": "31/01/2027"},       # fecha mal formada
    {"motivo": "x", "caduca": "2027-01-31"},                                    # sin id
    {"id": "", "motivo": "x", "caduca": "2027-01-31"},                          # id vacío
])
def test_ac4_entrada_incompleta_se_rechaza_y_falla_cerrado(repo, tmp_path, capsys, entry):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [entry]))) == 2
    assert "excepción" in capsys.readouterr().err


def test_ac4_entrada_duplicada_se_rechaza(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    e = {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "x", "caduca": "2027-01-31"}
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [e, dict(e)]))) == 2


def test_linea_base_ausente_o_rota_falla_cerrado(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert gate(repo, off, "--baseline", str(tmp_path / "no-existe.json")) == 2
    rota = tmp_path / "rota.json"
    rota.write_text("{no json")
    assert gate(repo, off, "--baseline", str(rota)) == 2
    sin_lista = tmp_path / "sin-lista.json"
    sin_lista.write_text(json.dumps({"version": 1}))
    assert gate(repo, off, "--baseline", str(sin_lista)) == 2


def test_fallo_de_red_en_modo_gate_falla_cerrado_con_mensaje(repo, tmp_path, capsys, monkeypatch):
    def boom(*a, **k):
        raise osv.AuditError("OSV no respondió tras 3 intentos (simulado)")
    monkeypatch.setattr(osv, "query_online", boom)
    rc = osv.main(["--root", str(repo), "--lockfile", "requirements.txt", "--format", "json",
                   "--fail-on", "high", "--today", TODAY, "--baseline", str(baseline(tmp_path, []))])
    assert rc == 2
    err = capsys.readouterr().err
    assert "falla cerrado" in err and "OSV no respondió" in err


def test_excepcion_sin_aviso_actual_se_informa_como_sobrante(repo, tmp_path, capsys):
    off = offline(tmp_path, [], {})
    base = baseline(tmp_path, [{"id": "GHSA-zzzz-zzzz-zzzz", "motivo": "x", "caduca": "2027-01-31"}])
    assert gate(repo, off, "--baseline", str(base)) == 0
    assert json.loads(capsys.readouterr().out)["gate"]["stale"] == ["GHSA-zzzz-zzzz-zzzz"]


def test_tabla_del_gate_nombra_aviso_y_paquete(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [])), fmt="table") == 1
    out = capsys.readouterr().out
    assert "GATE" in out and "GHSA-aaaa-bbbb-cccc" in out and "PyPI:pillow@9.0.0" in out


def test_sin_fail_on_el_informe_sigue_saliendo_cero(repo, tmp_path, capsys):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    rc = osv.main(["--root", str(repo), "--lockfile", "requirements.txt", "--offline", str(off), "--format", "json"])
    assert rc == 0
    assert "gate" not in json.loads(capsys.readouterr().out)


def test_fail_on_sin_baseline_se_rechaza(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    with pytest.raises(SystemExit) as exc:
        osv.main(["--root", str(repo), "--lockfile", "requirements.txt", "--offline", str(off), "--fail-on", "high"])
    assert exc.value.code == 2


def test_linea_base_versionada_es_valida():
    root = SCRIPT.parent.parent
    entries = osv.load_baseline(root / "docs" / "security" / "osv-baseline.json")
    assert isinstance(entries, list)
