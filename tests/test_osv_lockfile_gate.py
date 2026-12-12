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
    base = baseline(tmp_path, [{"id": "PYSEC-2022-1", "motivo": "sin versión corregida: aún no publicada", "caduca": "2027-01-31"}])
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
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: solo tests", "caduca": "2026-11-27"}])
    assert gate(repo, off, "--baseline", str(base)) == 1
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["expired"]] == ["GHSA-aaaa-bbbb-cccc"]
    assert [b["id"] for b in rep["gate"]["blocking"]] == ["GHSA-aaaa-bbbb-cccc"]


def test_excepcion_que_caduca_hoy_sigue_vigente(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: solo tests", "caduca": TODAY}])
    assert gate(repo, off, "--baseline", str(base)) == 0


@pytest.mark.parametrize("entry", [
    {"id": "GHSA-aaaa-bbbb-cccc", "caduca": "2027-01-31"},                      # sin motivo
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "   ", "caduca": "2027-01-31"},     # motivo vacío
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: fixture"},                             # sin caducidad
    {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: fixture", "caduca": "31/01/2027"},       # fecha mal formada
    {"motivo": "no alcanzable: fixture", "caduca": "2027-01-31"},                                    # sin id
    {"id": "", "motivo": "no alcanzable: fixture", "caduca": "2027-01-31"},                          # id vacío
])
def test_ac4_entrada_incompleta_se_rechaza_y_falla_cerrado(repo, tmp_path, capsys, entry):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [entry]))) == 2
    assert "excepción" in capsys.readouterr().err


def test_ac4_entrada_duplicada_se_rechaza(repo, tmp_path):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    e = {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: fixture", "caduca": "2027-01-31"}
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
    base = baseline(tmp_path, [{"id": "GHSA-zzzz-zzzz-zzzz", "motivo": "no alcanzable: fixture", "caduca": "2027-01-31"}])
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


def test_linea_base_sin_excepciones_de_orjson_ya_retirado():
    """Revisión r1 P1-2: Sonora ya no lleva orjson; sus excepciones sobrarían y el trinquete exigiría revisión."""
    root = SCRIPT.parent.parent
    lock = (root / "projects" / "savia-sonora" / "app" / "uv.lock").read_text()
    assert 'name = "orjson"' not in lock
    ids = {e["id"] for e in osv.load_baseline(root / "docs" / "security" / "osv-baseline.json")}
    assert not ids & {"GHSA-8w9h-qcf8-jg86", "GHSA-xx49-6mph-j9xm", "GHSA-x24x-6cph-g679"}


# ---------------------------------------------------------------- revisión: P1-2
# Motivo con prefijo de la spec, tope de caducidad y ratchet contra la línea base de git.
@pytest.mark.parametrize("motivo", ["x", "alcanzable pero da igual", "no alcanzable:", "no alcanzable:   ",
                                    "pendiente: algún día"])
def test_p1_2_motivo_sin_prefijo_valido_falla_cerrado(repo, tmp_path, capsys, motivo):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": motivo, "caduca": "2027-01-31"}])
    assert gate(repo, off, "--baseline", str(base)) == 2
    err = capsys.readouterr().err
    assert "motivo" in err and "no alcanzable:" in err


@pytest.mark.parametrize("motivo", ["no alcanzable: solo en tests", "sin versión corregida: upstream sin parche",
                                    "pendiente de subida: pillow en Sonora (S2)"])
def test_p1_2_motivos_con_prefijo_valido_pasan(repo, tmp_path, motivo):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": motivo, "caduca": "2027-01-31"}])
    assert gate(repo, off, "--baseline", str(base)) == 0


@pytest.mark.parametrize("motivo,caduca,rc", [
    ("no alcanzable: x", "2027-05-27", 0),         # hoy + 180: en el tope
    ("no alcanzable: x", "2027-05-28", 2),         # hoy + 181
    ("no alcanzable: x", "9999-12-31", 2),
    ("pendiente de subida: x", "2027-02-26", 0),   # hoy + 90: en el tope de la deuda sin revisar
    ("pendiente de subida: x", "2027-02-27", 2),   # hoy + 91
])
def test_p1_2_caducidad_con_tope(repo, tmp_path, capsys, motivo, caduca, rc):
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    base = baseline(tmp_path, [{"id": "GHSA-aaaa-bbbb-cccc", "motivo": motivo, "caduca": caduca}])
    assert gate(repo, off, "--baseline", str(base)) == rc
    if rc == 2:
        assert "caduca" in capsys.readouterr().err


def _git(cwd, *args):
    import subprocess
    subprocess.run(["git", "-C", str(cwd), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false",
                    *args], check=True, capture_output=True)


@pytest.fixture
def gitrepo(tmp_path):
    r = tmp_path / "r"
    (r / "docs").mkdir(parents=True)
    (r / "requirements.txt").write_text("pillow==9.0.0\n")
    _git(r, "init", "-q")
    return r


def _write_base(r, exceptions):
    p = r / "docs" / "osv-baseline.json"
    p.write_text(json.dumps({"version": 1, "exceptions": exceptions}))
    return p


A = {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "no alcanzable: a", "caduca": "2027-01-31"}
B = {"id": "GHSA-dddd-eeee-ffff", "motivo": "no alcanzable: b", "caduca": "2027-01-31"}


def _commit(r):
    _git(r, "add", "-A")
    _git(r, "commit", "-q", "-m", "base")


def ratchet_gate(r, off, ref="HEAD"):
    return osv.main(["--root", str(r), "--lockfile", "requirements.txt", "--offline", str(off), "--format", "json",
                     "--fail-on", "high", "--today", TODAY, "--baseline", str(r / "docs" / "osv-baseline.json"),
                     "--ratchet-base", ref])


def test_p1_2_ratchet_rechaza_excepcion_nueva(gitrepo, tmp_path, capsys):
    _write_base(gitrepo, [A])
    _commit(gitrepo)
    _write_base(gitrepo, [A, B])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off) == 1
    rep = json.loads(capsys.readouterr().out)
    assert rep["gate"]["ratchet"]["new"] == ["GHSA-dddd-eeee-ffff"]
    assert rep["gate"]["result"] == "bloquea"


def test_p1_2_ratchet_rechaza_caducidad_ampliada(gitrepo, tmp_path, capsys):
    _write_base(gitrepo, [A])
    _commit(gitrepo)
    _write_base(gitrepo, [{**A, "caduca": "2027-03-31"}])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off) == 1
    assert json.loads(capsys.readouterr().out)["gate"]["ratchet"]["extended"] == ["GHSA-aaaa-bbbb-cccc"]


def test_p1_2_ratchet_deja_encoger_y_acortar(gitrepo, tmp_path, capsys):
    _write_base(gitrepo, [A, B])
    _commit(gitrepo)
    _write_base(gitrepo, [{**A, "caduca": "2026-12-31"}])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off) == 0
    r = json.loads(capsys.readouterr().out)["gate"]["ratchet"]
    assert r["new"] == [] and r["extended"] == []


def test_p1_2_ratchet_sin_linea_base_en_la_base_es_arranque_no_bloqueo(gitrepo, tmp_path, capsys):
    # La PR que introduce la línea base no puede compararse con una rama destino que aún no la
    # tiene: si todas las entradas fueran altas, el gate bloquearía la única PR que lo instala.
    # (Codex P2, PR 1771). El resto del gate sigue activo: el aviso queda cubierto por la excepción.
    _commit(gitrepo)
    _write_base(gitrepo, [A])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off) == 0
    gate = json.loads(capsys.readouterr().out)["gate"]
    assert gate["ratchet"]["new"] == [] and gate["ratchet"]["bootstrap"] is True
    assert gate["result"] == "pasa"


def test_p1_2_ratchet_arranque_sigue_bloqueando_avisos_sin_excepcion(gitrepo, tmp_path, capsys):
    _commit(gitrepo)
    _write_base(gitrepo, [A])
    otro = {"GHSA-zzzz-zzzz-zzzz": vuln("GHSA-zzzz-zzzz-zzzz", ["PYSEC-2022-9"], V3_HIGH)}
    off = offline(tmp_path, ["GHSA-zzzz-zzzz-zzzz"], otro)
    assert ratchet_gate(gitrepo, off) == 1


def test_p1_2_ratchet_base_ilegible_sigue_fallando_cerrado(gitrepo, tmp_path, capsys):
    (gitrepo / "docs").mkdir(exist_ok=True)
    (gitrepo / "docs" / "osv-baseline.json").write_text("{no es json")
    _commit(gitrepo)
    _write_base(gitrepo, [A])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off) == 2


def test_p1_2_ratchet_tabla_lo_dice_en_voz_alta(gitrepo, tmp_path, capsys):
    _write_base(gitrepo, [A])
    _commit(gitrepo)
    _write_base(gitrepo, [A, B])
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    rc = osv.main(["--root", str(gitrepo), "--lockfile", "requirements.txt", "--offline", str(off),
                   "--fail-on", "high", "--today", TODAY, "--baseline", str(gitrepo / "docs" / "osv-baseline.json"),
                   "--ratchet-base", "HEAD"])
    assert rc == 1
    out = capsys.readouterr().out
    assert "EXCEPCIÓN NUEVA GHSA-dddd-eeee-ffff" in out and "requiere revisión humana" in out


def test_p1_2_ratchet_ref_inexistente_falla_cerrado(gitrepo, tmp_path, capsys):
    _write_base(gitrepo, [A])
    _commit(gitrepo)
    off = offline(tmp_path, ["GHSA-aaaa-bbbb-cccc"], HIGH)
    assert ratchet_gate(gitrepo, off, ref="no-existe-esta-ref") == 2
    assert "falla cerrado" in capsys.readouterr().err


# ---------------------------------------------------------------- revisión: P1-1
def test_p1_1_linea_base_versionada_cubre_los_avisos_reales_del_2026_11_28():
    root = SCRIPT.parent.parent
    entries = osv.load_baseline(root / "docs" / "security" / "osv-baseline.json", today=osv.date(2026, 11, 28))
    snap = root / "tests" / "fixtures" / "se466-osv-bloqueantes-20261128.txt"
    ids = {ln.strip() for ln in snap.read_text().splitlines() if ln.strip() and not ln.startswith("#")}
    assert len(ids) == 143
    # El 2026-12-05 la línea base se podó a los avisos que siguen vigentes tras las subidas de
    # versión: ya no cubre los 143 del snapshot, pero cada excepción debe seguir viniendo de él
    # (ninguna alta sin pasar por el ratchet) y no puede quedar vacía.
    base_ids = {e["id"] for e in entries}
    assert base_ids, "la línea base no puede quedar vacía"
    # Las excepciones `unpinned:` (auditoría Codex 2026-12-08, #1794) no son avisos OSV y no pueden
    # salir del snapshot. El requirements vendorizado de mcp-builder se fijó con `==` (2026-12-09):
    # ya no hay excepción unpinned alguna en la línea base.
    unpinned = {i for i in base_ids if i.startswith("unpinned:")}
    assert not unpinned, f"excepciones unpinned en la línea base: {sorted(unpinned)}"
    # Las dos dependencias de mcp-builder se consultan de verdad: fijadas con `==`, sin requirement suelto.
    req = root / "external" / "anthropic-skills" / "mcp-builder" / "scripts" / "requirements.txt"
    sueltos: list[str] = []
    deps = osv.parse_lockfile(str(req.relative_to(root)), req.read_text(), sueltos)
    assert not sueltos, f"requirements sin pin `==` en mcp-builder: {sueltos}"
    assert {(n, v) for _, n, v in deps} == {("anthropic", "0.39.0"), ("mcp", "1.30.0")}, sorted(deps)
    # Altas posteriores al snapshot, decididas por la operadora y con ámbito de lockfile: solo las tres
    # de orjson 3.11.9 en Sonora (2026-12-11, caducan el 2026-12-18). Cualquier otra sigue saliendo del snapshot.
    posteriores = {e["id"] for e in entries if e.get("lockfile") == "projects/savia-sonora/app/uv.lock"
                   and e["caduca"] == osv.date(2026, 12, 18)}
    assert posteriores <= {"GHSA-8w9h-qcf8-jg86", "GHSA-xx49-6mph-j9xm", "GHSA-x24x-6cph-g679"}
    extra = base_ids - ids - posteriores
    assert not extra, f"excepciones que no salen del snapshot del 2026-11-28: {sorted(extra)[:10]}"


def test_changelog_no_afirma_excepciones_unpinned_de_mcp_builder():
    # Revisión r1 (P2): el fragmento de CHANGELOG.d no puede seguir diciendo que se añaden
    # excepciones unpinned para mcp-builder: el requirements se fijó con `==` y no hay ninguna.
    frag = SCRIPT.parent.parent / "CHANGELOG.d" / "fix-auditoria-codex-p1-20261209.md"
    texto = frag.read_text()
    for falso in ("Se añaden dos excepciones", "2027-05-27", "saldrá en rojo", "ya en 2.x"):
        assert falso not in texto, f"el CHANGELOG conserva una afirmación falsa: {falso!r}"


# --- auditoría Codex 2026-12-08 (P1 #1794): requirement sin pin `==` no puede pasar el gate
UNPIN_ID = "unpinned:requirements.txt:audit-probe>=1"


def _sin_pin(tmp_path, content="audit-probe>=1\n"):
    r = tmp_path / "repo"
    r.mkdir()
    (r / "requirements.txt").write_text(content)
    off = tmp_path / "off.json"
    off.write_text(json.dumps({"batch": {"results": []}, "vulns": {}}))
    return r, off


def test_requirement_sin_pin_bloquea_el_gate(tmp_path, capsys):
    r, off = _sin_pin(tmp_path)
    assert gate(r, off, "--baseline", str(baseline(tmp_path, []))) == 1
    rep = json.loads(capsys.readouterr().out)
    assert rep["gate"]["result"] == "bloquea"
    assert [b["id"] for b in rep["gate"]["blocking"]] == [UNPIN_ID]


def test_requirement_sin_pin_con_excepcion_vigente_pasa(tmp_path, capsys):
    r, off = _sin_pin(tmp_path)
    base = baseline(tmp_path, [{"id": UNPIN_ID, "motivo": "no alcanzable: solo tests", "caduca": "2027-01-31"}])
    assert gate(r, off, "--baseline", str(base)) == 0
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["excepted"]] == [UNPIN_ID]


def test_requirement_sin_pin_con_excepcion_caducada_bloquea(tmp_path, capsys):
    r, off = _sin_pin(tmp_path)
    base = baseline(tmp_path, [{"id": UNPIN_ID, "motivo": "no alcanzable: solo tests", "caduca": "2026-11-27"}])
    assert gate(r, off, "--baseline", str(base)) == 1
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["expired"]] == [UNPIN_ID]


def test_requirement_con_pin_sigue_pasando(tmp_path):
    r, off = _sin_pin(tmp_path, "pillow==9.0.0\n")
    off.write_text(json.dumps({"batch": {"results": [{"vulns": []}]}, "vulns": {}}))
    assert gate(r, off, "--baseline", str(baseline(tmp_path, []))) == 0


# --- auditoría Codex 2026-12-08 (P2 #1794): lockfile versionado de ecosistema no soportado
@pytest.mark.parametrize("name", ["yarn.lock", "poetry.lock", "Pipfile.lock", "Gemfile.lock", "composer.lock", "go.sum"])
def test_lockfile_no_soportado_falla_cerrado_nombrando_el_fichero(tmp_path, capsys, name):
    import subprocess
    r = tmp_path / "repo"
    r.mkdir()
    subprocess.run(["git", "-C", str(r), "init", "-q"], check=True)
    (r / "requirements.txt").write_text("pillow==9.0.0\n")
    (r / "web").mkdir()
    (r / "web" / name).write_text("# lock\n")
    subprocess.run(["git", "-C", str(r), "add", "-A"], check=True)
    off = tmp_path / "off.json"
    off.write_text(json.dumps({"batch": {"results": [{"vulns": []}]}, "vulns": {}}))
    rc = osv.main(["--root", str(r), "--offline", str(off), "--format", "json", "--fail-on", "high",
                   "--today", TODAY, "--baseline", str(baseline(tmp_path, []))])
    assert rc == 2
    err = capsys.readouterr().err
    assert f"web/{name}" in err


# ---------------------------------------------------------------------------
# Excepción con ámbito de lockfile (decisión de la operadora del 2026-12-11: orjson solo en Sonora)
# ---------------------------------------------------------------------------
SCOPED_ID = "GHSA-aaaa-bbbb-cccc"


def _scoped(lockfile, caduca="2027-01-31", **extra):
    return {"id": SCOPED_ID, "motivo": "sin versión corregida: sin versión upstream", "caduca": caduca,
            "lockfile": lockfile, **extra}


def test_excepcion_con_ambito_cubre_su_lockfile(repo, tmp_path, capsys):
    off = offline(tmp_path, [SCOPED_ID], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [_scoped("requirements.txt")]))) == 0
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["excepted"]] == [SCOPED_ID]


def test_excepcion_con_ambito_no_cubre_otro_lockfile(repo, tmp_path, capsys):
    off = offline(tmp_path, [SCOPED_ID], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [_scoped("otro/uv.lock")]))) == 1
    rep = json.loads(capsys.readouterr().out)
    assert [b["id"] for b in rep["gate"]["blocking"]] == [SCOPED_ID]
    assert rep["gate"]["excepted"] == []


def test_excepcion_con_ambito_no_cubre_el_mismo_aviso_en_un_segundo_lockfile(repo, tmp_path, capsys):
    (repo / "otro.txt").write_text("pillow==9.0.0\n")
    off = offline(tmp_path, [SCOPED_ID], HIGH)
    rc = osv.main(["--root", str(repo), "--lockfile", "requirements.txt", "--lockfile", "otro.txt",
                   "--offline", str(off), "--format", "json", "--fail-on", "high", "--today", TODAY,
                   "--baseline", str(baseline(tmp_path, [_scoped("requirements.txt")]))])
    assert rc == 1
    assert [b["id"] for b in json.loads(capsys.readouterr().out)["gate"]["blocking"]] == [SCOPED_ID]


def test_excepcion_con_ambito_caducada_vuelve_a_bloquear(repo, tmp_path, capsys):
    off = offline(tmp_path, [SCOPED_ID], HIGH)
    base = baseline(tmp_path, [_scoped("requirements.txt", caduca="2026-11-27")])
    assert gate(repo, off, "--baseline", str(base)) == 1
    rep = json.loads(capsys.readouterr().out)
    assert [e["id"] for e in rep["gate"]["expired"]] == [SCOPED_ID]


@pytest.mark.parametrize("lockfile", ["", "   ", 7, ["requirements.txt"], None])
def test_lockfile_de_excepcion_invalido_se_rechaza(repo, tmp_path, capsys, lockfile):
    off = offline(tmp_path, [SCOPED_ID], HIGH)
    assert gate(repo, off, "--baseline", str(baseline(tmp_path, [_scoped(lockfile)]))) == 2
    assert "lockfile" in capsys.readouterr().err


def test_excepcion_con_ambito_de_lockfile_y_caducidad_fija_el_2026_12_18(tmp_path):
    root = SCRIPT.parent.parent
    ids = ["GHSA-8w9h-qcf8-jg86", "GHSA-xx49-6mph-j9xm", "GHSA-x24x-6cph-g679"]
    lock = "projects/savia-sonora/app/uv.lock"
    # Revisión r1 P1-2: las excepciones reales de orjson se retiraron; se conserva el mecanismo con entradas propias.
    path = baseline(tmp_path, [{"id": i, "motivo": "sin versión corregida: PyPI:orjson@3.11.9 sin versión corregida upstream",
                                "caduca": "2026-12-18", "lockfile": lock} for i in ids])
    entries = {e["id"]: e for e in osv.load_baseline(path, today=osv.date(2026, 12, 11))}
    for i in ids:
        assert entries[i]["lockfile"] == lock
        assert entries[i]["caduca"] == osv.date(2026, 12, 18)
        assert entries[i]["motivo"].startswith("sin versión corregida:")
    rep = {"advisories": [{"id": i, "ids": [i], "aliases": [], "severity": "high", "cvss": 7.5,
                           "packages": ["PyPI:orjson@3.11.9"], "lockfiles": [lock]} for i in ids],
           "lockfiles": [{"path": lock, "unpinned": []}]}
    vivo = osv.apply_gate(rep, list(entries.values()), "high", osv.date(2026, 12, 18))
    assert vivo["result"] == "pasa", vivo["blocking"]
    caducado = osv.apply_gate(rep, list(entries.values()), "high", osv.date(2026, 12, 19))
    assert caducado["result"] == "bloquea"
    assert sorted(b["id"] for b in caducado["blocking"]) == sorted(ids)
    # el mismo aviso en otro lockfile no queda cubierto
    for a in rep["advisories"]:
        a["lockfiles"] = ["otro/uv.lock"]
    otro = osv.apply_gate(rep, list(entries.values()), "high", osv.date(2026, 12, 11))
    assert otro["result"] == "bloquea"
