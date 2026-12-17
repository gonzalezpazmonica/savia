#!/usr/bin/env python3
"""SE-466 S1: audita los lockfiles del repo contra OSV (solo stdlib).

Lee los ficheros de dependencias versionados, consulta OSV en lote,
deduplica alias (un GHSA con su PYSEC cuenta 1) y emite una tabla o JSON
por fichero/paquete con severidad.

Fail-closed:
  - respuesta de red/JSON rota, lockfile ilegible, lockfile reconocido sin
    la estructura esperada, ningún lockfile descubierto, respuesta con forma
    inesperada o cualquier error imprevisto -> salida 2 (nunca «0 avisos»);
  - un aviso sin severidad se informa como «sin severidad» y el resumen
    lo cuenta como alto;
  - las líneas de requirements sin pin `==` no se pueden consultar: se
    listan por fichero en «unpinned» y se cuentan en el resumen; con --fail-on
    bloquean (salida 1) salvo excepción vigente con id `unpinned:<fichero>:<línea>`;
  - un lockfile versionado de un ecosistema no soportado (yarn.lock, poetry.lock,
    go.sum...) sale 2 nombrando el fichero, nunca se ignora;
  - los avisos retirados (`withdrawn`) no cuentan; se informa cuántos.

Salida sin --fail-on: 0 = auditoría completa (haya o no avisos), 2 = no se
pudo auditar.

Gate (SE-466 S3): `--fail-on high --baseline docs/security/osv-baseline.json`.
Sale 1 si queda algún aviso de severidad >= umbral («sin severidad» cuenta
como alto) que no esté cubierto por una excepción vigente de la línea base.
Cada excepción lleva `id` (el aviso o uno de sus alias), `motivo` y `caduca`
(AAAA-MM-DD, vigente hasta ese día incluido); una caducada no cubre nada y
el aviso vuelve a bloquear. Una excepción puede llevar `lockfiles: [rutas]`: entonces solo cubre el aviso si
todos los lockfiles donde aparece están en esa lista (el mismo id en otro lockfile bloquea);
una ruta inexistente es error de formato. El ratchet trata ampliar el ámbito como ampliar la caducidad.
Una línea base ausente, rota o con entradas
incompletas o duplicadas sale 2 (falla cerrado), igual que la red.

Modo offline: `--offline respuesta.json` con la forma
  {"batch": <respuesta de /v1/querybatch>, "vulns": {"<id>": <vuln OSV>}}
donde batch.results se alinea por posición con las consultas ordenadas por
(ecosistema, paquete, versión). `--record fichero` guarda esa forma desde
una ejecución en línea para producir fixtures.
"""
from __future__ import annotations

import argparse
import json
import posixpath
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timezone
from pathlib import Path

OSV_BATCH_URL = "https://api.osv.dev/v1/querybatch"
OSV_VULN_URL = "https://api.osv.dev/v1/vulns/"
BATCH_SIZE = 500
TIMEOUT_S = 20
RETRIES = 3
MAX_PAGES = 100
LABEL_RANK = {"sin severidad": 5, "critical": 4, "high": 3, "moderate": 2, "low": 1, "none": 0}
HIGH_OR_ABOVE = {"critical", "high", "sin severidad"}

LOCK_NAMES = {"package-lock.json", "pnpm-lock.yaml", "Cargo.lock", "uv.lock"}
# Lockfiles de otros ecosistemas: versionarlos sin poder auditarlos es un hueco, no un «0 avisos».
UNSUPPORTED_LOCK_NAMES = {
    "yarn.lock", "poetry.lock", "Pipfile.lock", "pdm.lock", "composer.lock", "Gemfile.lock",
    "go.sum", "bun.lock", "bun.lockb", "npm-shrinkwrap.json", "packages.lock.json",
    "gradle.lockfile", "pubspec.lock", "mix.lock", "Podfile.lock", "Package.resolved",
}
REQ_RE = re.compile(r"(^|/)requirements[^/]*\.(txt|lock)$|\.lock\.txt$|(^|/)requirements\.lock$")


class AuditError(Exception):
    """Fallo que impide una auditoría fiable (salida 2)."""


# ---------------------------------------------------------------- discovery
def _tracked(root: Path) -> list[str]:
    try:
        out = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z"],
            check=True, capture_output=True, timeout=60,
        ).stdout.decode("utf-8")
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError) as exc:
        raise AuditError(f"no se pudo listar ficheros con git: {exc}") from exc
    return [rel for rel in out.split("\0") if rel]


def discover(root: Path) -> list[str]:
    return sorted(rel for rel in _tracked(root) if Path(rel).name in LOCK_NAMES or REQ_RE.search(rel))


def unsupported(rels: list[str]) -> list[str]:
    return sorted(rel for rel in rels if Path(rel).name in UNSUPPORTED_LOCK_NAMES)


# ------------------------------------------------------------------ parsers
def _parse_package_lock(text: str) -> set[tuple[str, str, str]]:
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("package-lock no es un objeto JSON")
    pkgs: set[tuple[str, str, str]] = set()
    entries = data.get("packages")
    if isinstance(entries, dict):
        for key, meta in entries.items():
            # "" es la raíz; claves sin node_modules/ son fuentes de workspaces, no paquetes del registro
            if "node_modules/" not in key or not isinstance(meta, dict) or meta.get("link"):
                continue
            # alias npm: (node_modules/alias -> name: paquete real)
            name = meta.get("name") if isinstance(meta.get("name"), str) else key.rsplit("node_modules/", 1)[-1]
            ver = meta.get("version")
            if name and isinstance(ver, str):
                pkgs.add(("npm", name, ver))
    else:
        def walk(deps: dict) -> None:
            for name, meta in deps.items():
                if isinstance(meta, dict):
                    if isinstance(meta.get("version"), str):
                        pkgs.add(("npm", name, meta["version"]))
                    if isinstance(meta.get("dependencies"), dict):
                        walk(meta["dependencies"])
        deps = data.get("dependencies")
        if not isinstance(deps, dict):
            raise ValueError("package-lock sin «packages» ni «dependencies» (formato no reconocido)")
        walk(deps)
    return pkgs


_PNPM_KEY = re.compile(r"^/?(@?[^@(\s]+)@([^(@\s:]+)")
_PNPM_OLD = re.compile(r"^/(@[^/]+/[^/]+|[^/]+)/([^/(_\s:]+)")


def _pnpm_major(text: str) -> int | None:
    m = re.search(r"(?m)^lockfileVersion:\s*['\"]?(\d+)", text)
    return int(m.group(1)) if m else None


def _parse_pnpm(text: str) -> set[tuple[str, str, str]]:
    major = _pnpm_major(text)
    if major is None:
        raise ValueError("pnpm-lock sin lockfileVersion (formato no reconocido)")
    # v5 usa claves /nombre/versión(_peers); v6+ usa [/]nombre@versión(peers)
    key_re = _PNPM_OLD if major < 6 else _PNPM_KEY
    pkgs: set[tuple[str, str, str]] = set()
    in_packages = False
    for line in text.splitlines():
        if re.match(r"^\S", line):
            in_packages = line.strip() == "packages:"
            continue
        if not in_packages:
            continue
        m = re.match(r"^  ('([^']+)'|\"([^\"]+)\"|([^\s'\"][^:]*[^\s:]|[^\s'\":])):\s*$", line)
        if not m:
            continue
        key = m.group(2) or m.group(3) or m.group(4)
        mm = key_re.match(key)
        if not mm:
            raise ValueError(f"pnpm-lock: clave de paquete no reconocida «{key}»")
        pkgs.add(("npm", mm.group(1), mm.group(2)))
    return pkgs


_CARGO_CRATES_IO = frozenset({
    "registry+https://github.com/rust-lang/crates.io-index",
    "sparse+https://index.crates.io/",
})


def _cargo_registry(src: str) -> bool:
    # solo crates.io (índice git o sparse), por igualdad exacta: una subcadena aceptaría
    # «sparse+https://otro.example/index.crates.io/», que no es crates.io en OSV
    return src.strip().strip('"') in _CARGO_CRATES_IO


def _uv_registry(src: str) -> bool:
    return "registry" in src


def _toml_packages(text: str, ecosystem: str, registry_ok) -> set[tuple[str, str, str]]:
    """registry_ok(source) -> bool decide si el paquete viene del registro público."""
    blocks = re.split(r"(?m)^\[\[package\]\]\s*$", text)[1:]
    if not blocks:
        raise ValueError("sin bloques [[package]] (truncado o formato no reconocido)")
    pkgs: set[tuple[str, str, str]] = set()
    for block in blocks:
        # solo la cabecera del bloque: hasta la siguiente tabla [..]
        head = re.split(r"(?m)^\[", block, maxsplit=1)[0]
        name = re.search(r'(?m)^name\s*=\s*"([^"]+)"', head)
        ver = re.search(r'(?m)^version\s*=\s*"([^"]+)"', head)
        src = re.search(r"(?m)^source\s*=\s*(.+)$", head)
        if not name or not ver:
            raise ValueError("bloque [[package]] sin name/version")
        if not src or not registry_ok(src.group(1)):
            continue
        pkgs.add((ecosystem, name.group(1), ver.group(1)))
    return pkgs


def _parse_requirements(text: str, unpinned: list[str] | None = None) -> set[tuple[str, str, str]]:
    pkgs: set[tuple[str, str, str]] = set()
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].split(" --", 1)[0].strip().rstrip("\\").strip()
        if not line or line.startswith("-"):
            continue
        m = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)(\[[^\]]*\])?\s*==\s*([A-Za-z0-9._+!-]+)", line)
        if m:
            name = re.sub(r"[-_.]+", "-", m.group(1)).lower()
            pkgs.add(("PyPI", name, m.group(3)))
        elif unpinned is not None:
            unpinned.append(line)
    return pkgs


def parse_lockfile(path: str, text: str, unpinned: list[str] | None = None) -> set[tuple[str, str, str]]:
    name = Path(path).name
    if name == "package-lock.json":
        return _parse_package_lock(text)
    if name == "pnpm-lock.yaml":
        return _parse_pnpm(text)
    if name == "Cargo.lock":
        return _toml_packages(text, "crates.io", _cargo_registry)
    if name == "uv.lock":
        return _toml_packages(text, "PyPI", _uv_registry)
    return _parse_requirements(text, unpinned)


def read_lockfiles(root: Path, rels: list[str]) -> tuple[dict[str, set[tuple[str, str, str]]], dict[str, list[str]]]:
    result, unpinned = {}, {}
    for rel in rels:
        try:
            text = (root / rel).read_text(encoding="utf-8")
            unpinned[rel] = []
            result[rel] = parse_lockfile(rel, text, unpinned[rel])
        except (OSError, UnicodeDecodeError, ValueError) as exc:  # JSONDecodeError es ValueError
            raise AuditError(f"lockfile ilegible {rel}: {exc}") from exc
    return result, unpinned


# --------------------------------------------------------------------- OSV
def _http_json(url: str, payload: dict | None) -> dict:
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        url, data=data, headers={"Content-Type": "application/json", "User-Agent": "savia-osv-lockfile-audit"})
    last: Exception | None = None
    for attempt in range(RETRIES):
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT_S) as resp:  # noqa: S310 (https fijo)
                return json.loads(resp.read().decode("utf-8"))
        except (urllib.error.URLError, OSError, ValueError) as exc:
            last = exc
            if attempt < RETRIES - 1:
                time.sleep(2 ** attempt)
    raise AuditError(f"OSV no respondió tras {RETRIES} intentos ({url}): {last}")


def _vuln_refs(item: dict) -> list[str]:
    """Ids de avisos de un resultado de querybatch; forma inesperada -> AuditError."""
    vulns = item.get("vulns", [])
    if not isinstance(vulns, list):
        raise AuditError("«vulns» de un resultado no es una lista")
    ids = []
    for v in vulns:
        if not isinstance(v, dict) or not isinstance(v.get("id"), str) or not v["id"]:
            raise AuditError("aviso sin «id» en la respuesta")
        ids.append(v["id"])
    return ids


def query_online(queries: list[tuple[str, str, str]]) -> tuple[dict, dict]:
    results: list[dict] = []
    for i in range(0, len(queries), BATCH_SIZE):
        chunk = queries[i:i + BATCH_SIZE]
        body = {"queries": [{"package": {"name": n, "ecosystem": e}, "version": v} for e, n, v in chunk]}
        resp = _http_json(OSV_BATCH_URL, body)
        res = resp.get("results") if isinstance(resp, dict) else None
        if not isinstance(res, list) or len(res) != len(chunk):
            raise AuditError("respuesta querybatch con forma inesperada")
        for (e, n, v), item in zip(chunk, res):
            if not isinstance(item, dict):
                raise AuditError("resultado querybatch no es un objeto")
            vulns = _vuln_refs(item)
            token = item.get("next_page_token")
            seen: set[str] = set()
            while token:  # paginación de un paquete con muchos avisos
                if token in seen or len(seen) >= MAX_PAGES:
                    raise AuditError(f"paginación OSV sin fin para {e}:{n}@{v}")
                seen.add(token)
                page = _http_json(OSV_BATCH_URL, {"queries": [{
                    "package": {"name": n, "ecosystem": e}, "version": v, "page_token": token}]})
                pr = page.get("results") if isinstance(page, dict) else None
                if not isinstance(pr, list) or len(pr) != 1 or not isinstance(pr[0], dict):
                    raise AuditError("página querybatch con forma inesperada")
                vulns += _vuln_refs(pr[0])
                token = pr[0].get("next_page_token")
            results.append({"vulns": [{"id": i} for i in vulns]})
    ids = sorted({v["id"] for r in results for v in r["vulns"]})
    with ThreadPoolExecutor(max_workers=8) as pool:
        details = list(pool.map(lambda i: _http_json(OSV_VULN_URL + urllib.parse.quote(i, safe=""), None), ids))
    return {"results": results}, dict(zip(ids, details))


# ---------------------------------------------------------------- severity
_W = {"AV": {"N": 0.85, "A": 0.62, "L": 0.55, "P": 0.2},
      "AC": {"L": 0.77, "H": 0.44},
      "UI": {"N": 0.85, "R": 0.62},
      "CIA": {"H": 0.56, "L": 0.22, "N": 0.0}}


def _roundup(x: float) -> float:
    i = int(round(x * 100000))
    return i / 100000.0 if i % 10000 == 0 else (i // 10000 + 1) / 10.0


def cvss3_score(vector: str) -> float | None:
    """Puntuación base CVSS v3.x; None si el vector no es v3 o es inválido."""
    if not vector.startswith("CVSS:3"):
        return None
    try:
        m = dict(p.split(":", 1) for p in vector.split("/")[1:])
        changed = m["S"] == "C"
        pr = {"N": 0.85, "L": 0.68 if changed else 0.62, "H": 0.5 if changed else 0.27}[m["PR"]]
        iss = 1 - (1 - _W["CIA"][m["C"]]) * (1 - _W["CIA"][m["I"]]) * (1 - _W["CIA"][m["A"]])
        impact = 7.52 * (iss - 0.029) - 3.25 * (iss - 0.02) ** 15 if changed else 6.42 * iss
        expl = 8.22 * _W["AV"][m["AV"]] * _W["AC"][m["AC"]] * pr * _W["UI"][m["UI"]]
        if impact <= 0:
            return 0.0
        raw = 1.08 * (impact + expl) if changed else impact + expl
        return _roundup(min(raw, 10.0))
    except (KeyError, ValueError):
        return None


def _label_from_score(score: float) -> str:
    return ("critical" if score >= 9.0 else "high" if score >= 7.0
            else "moderate" if score >= 4.0 else "low" if score > 0.0 else "none")


def severity_of(vuln: dict) -> tuple[str, float | None]:
    """(etiqueta, cvss). Sin dato utilizable -> «sin severidad»."""
    score = None
    for s in vuln.get("severity") or []:
        if isinstance(s, dict) and isinstance(s.get("score"), str):
            sc = cvss3_score(s["score"])
            if sc is not None:
                score = sc if score is None else max(score, sc)
    if score is not None:
        return _label_from_score(score), score
    db = vuln.get("database_specific")
    label = db.get("severity") if isinstance(db, dict) else None
    if isinstance(label, str) and label.strip().lower() in LABEL_RANK and label.strip().lower() != "sin severidad":
        return label.strip().lower(), None
    return "sin severidad", None


def _known_rank(label: str) -> int:
    # «sin severidad» queda por debajo de cualquier dato conocido (incluido «none»)
    return -1 if label == "sin severidad" else LABEL_RANK[label]


def canonical_id(vuln: dict) -> str:
    """GHSA si lo hay entre id/alias; si no CVE; si no el propio id."""
    ids = sorted({vuln["id"], *[a for a in vuln.get("aliases") or [] if isinstance(a, str)]})
    for prefix in ("GHSA-", "CVE-"):
        for i in ids:
            if i.startswith(prefix):
                return i
    return vuln["id"]


# ------------------------------------------------------------------ report
def build_report(locks: dict[str, set], batch: dict, vulns: dict, queries: list, source: str,
                 unpinned: dict[str, list[str]] | None = None) -> dict:
    unpinned = unpinned or {}
    results = batch.get("results") if isinstance(batch, dict) else None
    if not isinstance(results, list) or len(results) != len(queries):
        raise AuditError("la respuesta no se alinea con las consultas (¿lockfiles cambiados?)")
    by_query = {}
    for q, item in zip(queries, results):
        if not isinstance(item, dict):
            raise AuditError("resultado de consulta con forma inesperada")
        by_query[q] = _vuln_refs(item)
    advisories: dict[str, dict] = {}
    withdrawn: set[str] = set()
    files = []
    for path in sorted(locks):
        entries = []
        for eco, name, ver in sorted(locks[path]):
            for vid in by_query.get((eco, name, ver), []):
                vuln = vulns.get(vid)
                if not isinstance(vuln, dict) or vuln.get("id") != vid:
                    raise AuditError(f"falta el detalle OSV de {vid}")
                if vuln.get("withdrawn"):
                    withdrawn.add(vid)
                    continue
                canon = canonical_id(vuln)
                label, score = severity_of(vuln)
                adv = advisories.setdefault(canon, {
                    "id": canon, "ids": [], "severity": label, "cvss": score, "packages": []})
                if vid not in adv["ids"]:
                    adv["ids"].append(vid)
                adv.setdefault("aliases", set()).update(
                    a for a in vuln.get("aliases") or [] if isinstance(a, str))
                # un alias con severidad conocida gana a uno sin ella (PYSEC suele no traerla)
                if _known_rank(label) > _known_rank(adv["severity"]):
                    adv["severity"], adv["cvss"] = label, score
                elif label == adv["severity"] and adv["cvss"] is None and score is not None:
                    adv["cvss"] = score
                adv["packages"].append(f"{eco}:{name}@{ver}")
                entries.append({"package": name, "version": ver, "ecosystem": eco,
                                "advisory": canon, "osv_id": vid})
        for e in entries:
            advisories[e["advisory"]].setdefault("lockfiles", set()).add(path)
        files.append({"path": path, "packages": len(locks[path]), "alerts": len(entries),
                      "findings": entries, "unpinned": unpinned.get(path, [])})
    # cada fila muestra la severidad del aviso fusionado, para que tabla y resumen cuadren
    for f in files:
        for e in f["findings"]:
            adv = advisories[e["advisory"]]
            e["severity"], e["cvss"] = adv["severity"], adv["cvss"]
    for adv in advisories.values():
        adv["ids"].sort()
        adv["aliases"] = sorted(adv.get("aliases", set()) - set(adv["ids"]))
        adv["packages"] = sorted(set(adv["packages"]))
        adv["lockfiles"] = sorted(adv.get("lockfiles", set()))
    by_sev: dict[str, int] = {}
    for adv in advisories.values():
        by_sev[adv["severity"]] = by_sev.get(adv["severity"], 0) + 1
    return {
        "source": source,
        "summary": {
            "lockfiles": len(files),
            "packages": len(queries),
            "unique_advisories": len(advisories),
            "by_severity": dict(sorted(by_sev.items())),
            "high_or_above": sum(n for k, n in by_sev.items() if k in HIGH_OR_ABOVE),
            "withdrawn_ignored": len(withdrawn),
            "unpinned": sum(len(f["unpinned"]) for f in files),
            "note": "«sin severidad» se cuenta como alto (fail-closed)",
        },
        "lockfiles": files,
        "advisories": sorted(advisories.values(), key=lambda a: (-LABEL_RANK[a["severity"]], a["id"])),
    }


def render_table(rep: dict) -> str:
    lines = ["FICHERO  PAQUETE  VERSIÓN  AVISO  SEVERIDAD  CVSS"]
    for f in rep["lockfiles"]:
        lines.append(f"{f['path']}  ({f['packages']} paquetes, {f['alerts']} avisos con alias)")
        for u in f["unpinned"]:
            lines.append(f"  AVISO sin pin, no auditado: {u}")
        for e in f["findings"]:
            cv = "-" if e["cvss"] is None else f"{e['cvss']:.1f}"
            lines.append(f"  {e['package']}  {e['version']}  {e['advisory']}  {e['severity']}  {cv}")
    s = rep["summary"]
    lines.append("")
    lines.append(f"Avisos únicos: {s['unique_advisories']}  |  alto o peor (incl. sin severidad): "
                 f"{s['high_or_above']}  |  por severidad: {s['by_severity']}  |  "
                 f"lockfiles: {s['lockfiles']}  paquetes: {s['packages']}  sin pin: {s['unpinned']}  "
                 f"retirados ignorados: {s['withdrawn_ignored']}  [{rep['source']}]")
    return "\n".join(lines)


# -------------------------------------------------------------------- gate
FAIL_ON_RANK = {"high": LABEL_RANK["high"], "critical": LABEL_RANK["critical"]}


def _gate_rank(label: str) -> int:
    # fail-closed: «sin severidad» cuenta como alto, no como crítico
    return LABEL_RANK["high"] if label == "sin severidad" else LABEL_RANK[label]


# Prefijo obligatorio del motivo -> días máximos de caducidad desde hoy. «pendiente de subida» es
# deuda conocida (hay versión corregida y falta subirla, S2/S5): tope más corto para que vuelva pronto.
MOTIVO_PREFIXES = {"no alcanzable:": 180, "sin versión corregida:": 180, "pendiente de subida:": 90}


def _check_motivo(vid: str, motivo: str) -> int:
    for pre, days in MOTIVO_PREFIXES.items():
        if motivo.startswith(pre) and motivo[len(pre):].strip():
            return days
    raise AuditError(f"excepción {vid}: «motivo» debe empezar por "
                     f"{' / '.join(repr(p) for p in MOTIVO_PREFIXES)} seguido de la explicación ({motivo!r})")


def _check_scope(vid: str, scope, root: Path) -> list[str]:
    """Campo opcional `lockfiles`: lista no vacía de rutas relativas a `root` que existen (fail-closed)."""
    if (not isinstance(scope, list) or not scope
            or not all(isinstance(x, str) and x.strip() for x in scope)):
        raise AuditError(f"excepción {vid}: «lockfiles» debe ser una lista no vacía de rutas ({scope!r})")
    out = sorted({x.strip() for x in scope})
    real_root = root.resolve()
    for rel in out:
        # el gate compara rutas léxicas con las que descubre CI: solo vale la forma canónica (sin
        # `./`, `..`, `//` ni absolutas), y la identidad del fichero no puede depender de un symlink
        if posixpath.normpath(rel) != rel or rel.startswith("/") or rel == ".." or rel.startswith("../"):
            raise AuditError(f"excepción {vid}: «lockfiles» exige rutas canónicas relativas a la raíz "
                             f"(sin './', '..', '//' ni absolutas): {rel}")
        path = root / rel
        if not path.is_file():
            raise AuditError(f"excepción {vid}: «lockfiles» apunta a una ruta inexistente: {rel}")
        if path.resolve() != real_root / rel:
            raise AuditError(f"excepción {vid}: «lockfiles» pasa por un symlink y no identifica al "
                             f"fichero que se audita: {rel}")
    return out


def _check_package(vid: str, e: dict) -> dict:
    """Identidad obligatoria del paquete afectado: `ecosystem`, `package` y `version` (cadena o lista)."""
    ver = e.get("version")
    vers = [ver] if isinstance(ver, str) else ver
    if (not isinstance(vers, list) or not vers
            or not all(isinstance(v, str) and v.strip() for v in vers)):
        raise AuditError(f"excepción {vid}: falta «version» (cadena o lista no vacía de versiones)")
    for k in ("ecosystem", "package"):
        if not isinstance(e.get(k), str) or not e[k].strip():
            raise AuditError(f"excepción {vid}: falta «{k}»")
    return {"ecosystem": e["ecosystem"].strip(), "package": e["package"].strip(),
            "version": sorted({v.strip() for v in vers})}


def _covers_packages(m: dict, packages: list[str]) -> bool:
    """La excepción cubre el aviso solo si TODOS sus paquetes afectados son los que ella declara."""
    if not all(k in m for k in ("ecosystem", "package", "version")):
        return False
    vers = [m["version"]] if isinstance(m["version"], str) else m["version"]
    allowed = {f"{m['ecosystem']}:{m['package']}@{v}" for v in vers}
    return bool(packages) and set(packages) <= allowed


def load_baseline(path: Path, today: date | None = None, root: Path | None = None) -> list[dict]:
    """Lee y valida la línea base de excepciones; cualquier defecto -> AuditError.

    `lockfiles` (opcional) acota la excepción a esos lockfiles; sin el campo vale para todos."""
    today = today or datetime.now(timezone.utc).date()
    root = Path(root) if root is not None else Path.cwd()
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise AuditError(f"línea base de excepciones ilegible {path}: {exc}") from exc
    entries = data.get("exceptions") if isinstance(data, dict) else None
    if not isinstance(entries, list):
        raise AuditError(f"línea base {path}: falta la lista «exceptions»")
    seen: set[str] = set()
    out = []
    for n, e in enumerate(entries, 1):
        if not isinstance(e, dict):
            raise AuditError(f"excepción #{n}: no es un objeto")
        vid, motivo, caduca = e.get("id"), e.get("motivo"), e.get("caduca")
        if not isinstance(vid, str) or not vid.strip():
            raise AuditError(f"excepción #{n}: falta «id» del aviso")
        vid = vid.strip()
        if not isinstance(motivo, str) or not motivo.strip():
            raise AuditError(f"excepción {vid}: falta «motivo»")
        try:
            if not isinstance(caduca, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", caduca):
                raise ValueError(caduca)
            expires = date.fromisoformat(caduca)
        except ValueError as exc:
            raise AuditError(f"excepción {vid}: «caduca» debe ser AAAA-MM-DD ({caduca!r})") from exc
        motivo = motivo.strip()
        max_days = _check_motivo(vid, motivo)
        if (expires - today).days > max_days:
            raise AuditError(f"excepción {vid}: «caduca» {caduca} supera el tope de {max_days} días desde "
                             f"{today.isoformat()} para «{motivo.split(':', 1)[0]}:»")
        if vid in seen:
            raise AuditError(f"excepción {vid}: duplicada")
        seen.add(vid)
        entry = {"id": vid, "motivo": motivo, "caduca": expires}
        if "lockfiles" in e:
            entry["lockfiles"] = _check_scope(vid, e["lockfiles"], root)
        if not vid.startswith("unpinned:"):
            entry.update(_check_package(vid, e))
        out.append(entry)
    return out


def _git(root: Path, *args: str) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError) as exc:
        raise AuditError(f"ratchet: no se pudo ejecutar git: {exc}") from exc


def _ident_of(e: dict) -> tuple[str, str, list[str]] | None:
    """(ecosystem, package, versiones) tal como figura en una entrada cruda; None si la entrada no la declara."""
    if not all(isinstance(e.get(k), str) for k in ("ecosystem", "package")):
        return None
    ver = e.get("version")
    vers = [ver] if isinstance(ver, str) else ver
    if not isinstance(vers, list) or not vers or not all(isinstance(v, str) for v in vers):
        return None
    return e["ecosystem"].strip(), e["package"].strip(), sorted({v.strip() for v in vers})


def load_ratchet_base(root: Path, baseline: Path, ref: str) -> dict[str, tuple] | None:
    """{id: (caduca, lockfiles|None, identidad|None)} de la línea base tal como está en `ref`.

    Sin fichero en `ref` -> None (arranque): la PR que instala la línea base no puede compararse con
    una rama destino que aún no la tiene; tratar todo como alta bloquearía esa única PR para siempre.
    Un fichero presente pero ilegible sigue fallando cerrado."""
    if _git(root, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}").returncode != 0:
        raise AuditError(f"ratchet: la referencia {ref!r} no existe en el repo")
    top = _git(root, "rev-parse", "--show-toplevel")
    if top.returncode != 0:
        raise AuditError(f"ratchet: {root} no es un repo git")
    try:
        rel = Path(baseline).resolve().relative_to(Path(top.stdout.strip()).resolve()).as_posix()
    except ValueError as exc:
        raise AuditError(f"ratchet: la línea base {baseline} está fuera del repo") from exc
    if _git(root, "cat-file", "-e", f"{ref}:{rel}").returncode != 0:
        return None
    shown = _git(root, "show", f"{ref}:{rel}")
    try:
        data = json.loads(shown.stdout) if shown.returncode == 0 else None
        entries = data["exceptions"]
        return {str(e["id"]).strip(): (str(e.get("caduca", "")),
                                       sorted(map(str, e["lockfiles"])) if isinstance(e.get("lockfiles"), list) else None,
                                       _ident_of(e))
                for e in entries}
    except (ValueError, KeyError, TypeError) as exc:
        raise AuditError(f"ratchet: la línea base en {ref} es ilegible") from exc


def _scope_widened(old: list[str] | None, new: list[str] | None) -> bool:
    """Ampliar = pasar de acotada a global, o añadir lockfiles al ámbito. Acotar nunca amplía."""
    if old is None:
        return False
    return new is None or not set(new) <= set(old)


def _ident_widened(old: tuple | None, e: dict) -> bool:
    """Ampliar = otro ecosistema/paquete o versiones fuera de las ya cubiertas. Sin identidad en la base la
    excepción cubría cualquier paquete: declararla acota. Quitarla en la nueva es imposible (load_baseline la exige)."""
    if old is None:
        return False
    new = _ident_of(e)
    if new is None:
        return True
    return new[:2] != old[:2] or not set(new[2]) <= set(old[2])


def apply_ratchet(exceptions: list[dict], base: dict[str, tuple] | None, ref: str) -> dict:
    if base is None:
        return {"base": ref, "new": [], "extended": [], "bootstrap": True}
    new = sorted(e["id"] for e in exceptions if e["id"] not in base)
    extended = sorted(e["id"] for e in exceptions
                      if e["id"] in base and (e["caduca"].isoformat() > base[e["id"]][0]
                                              or _scope_widened(base[e["id"]][1], e.get("lockfiles"))
                                              or _ident_widened(base[e["id"]][2], e)))
    return {"base": ref, "new": new, "extended": extended}


def unpinned_id(path: str, req: str) -> str:
    """Id de excepción para una dependencia sin pin: `unpinned:<lockfile>:<línea de requirements>`."""
    return f"unpinned:{path}:{req}"


def apply_gate(rep: dict, exceptions: list[dict], fail_on: str, today: date, ratchet: dict | None = None) -> dict:
    threshold = FAIL_ON_RANK[fail_on]
    by_id = {e["id"]: e for e in exceptions}
    used: set[str] = set()
    blocking, excepted, expired = [], [], []
    for adv in rep["advisories"]:
        if _gate_rank(adv["severity"]) < threshold:
            continue
        matches = [by_id[i] for i in sorted({adv["id"], *adv["ids"], *adv.get("aliases", [])}) if i in by_id]
        used.update(m["id"] for m in matches)
        # excepción acotada: solo cubre si TODOS los lockfiles donde aparece el aviso están en su ámbito
        matches = [m for m in matches if "lockfiles" not in m or set(adv.get("lockfiles", [])) <= set(m["lockfiles"])]
        # ... y solo si todos los paquetes afectados son los que la excepción declara (ecosistema, nombre, versión)
        matches = [m for m in matches if _covers_packages(m, adv["packages"])]
        live = [m for m in matches if m["caduca"] >= today]
        row = {"id": adv["id"], "severity": adv["severity"], "cvss": adv["cvss"], "packages": adv["packages"]}
        if live:
            excepted.append({**row, "motivo": live[0]["motivo"], "caduca": live[0]["caduca"].isoformat()})
            continue
        if matches:
            expired.append({**row, "caduca": max(m["caduca"] for m in matches).isoformat()})
        blocking.append(row)
    # fail-closed: una dependencia sin pin `==` no se consulta en OSV, así que no puede dar «pasa»
    for f in rep["lockfiles"]:
        for req in f["unpinned"]:
            uid = unpinned_id(f["path"], req)
            row = {"id": uid, "severity": "sin pin", "cvss": None, "packages": [req]}
            match = by_id.get(uid)
            if match:
                used.add(uid)
            if match and match["caduca"] >= today:
                excepted.append({**row, "motivo": match["motivo"], "caduca": match["caduca"].isoformat()})
                continue
            if match:
                expired.append({**row, "caduca": match["caduca"].isoformat()})
            blocking.append(row)
    stale = sorted(e["id"] for e in exceptions if e["id"] not in used)
    grew = bool(ratchet and (ratchet["new"] or ratchet["extended"]))
    return {"fail_on": fail_on, "today": today.isoformat(),
            "result": "bloquea" if blocking or grew else "pasa",
            "blocking": blocking, "excepted": excepted, "expired": expired, "stale": stale,
            "ratchet": ratchet}


def render_gate(g: dict) -> str:
    lines = ["", f"GATE (--fail-on {g['fail_on']}, hoy {g['today']}): {g['result'].upper()}"]
    for b in g["blocking"]:
        cv = "-" if b["cvss"] is None else f"{b['cvss']:.1f}"
        lines.append(f"  BLOQUEA {b['id']}  {b['severity']}  {cv}  {' '.join(b['packages'])}")
    for e in g["expired"]:
        lines.append(f"  EXCEPCIÓN CADUCADA el {e['caduca']}: {e['id']} (vuelve a bloquear)")
    for e in g["excepted"]:
        lines.append(f"  exceptuado hasta {e['caduca']}: {e['id']} — {e['motivo']}")
    for s in g["stale"]:
        lines.append(f"  excepción sobrante (sin aviso actual, retírala): {s}")
    r = g.get("ratchet")
    if r and r.get("bootstrap"):
        lines.append(f"  ratchet en arranque: {r['base']} aún no tiene la línea base; se comparará desde el siguiente cambio")
    if r:
        for i in r["new"]:
            lines.append(f"  EXCEPCIÓN NUEVA {i} respecto a {r['base']}: requiere revisión humana")
        for i in r["extended"]:
            lines.append(f"  CADUCIDAD AMPLIADA {i} respecto a {r['base']}: requiere revisión humana")
    lines.append(f"Bloquean: {len(g['blocking'])}  |  exceptuados: {len(g['excepted'])}  |  "
                 f"caducados: {len(g['expired'])}  |  sobrantes: {len(g['stale'])}")
    if g["blocking"]:
        lines.append("Para desbloquear: sube la versión afectada o añade una excepción con id, motivo y "
                     "caduca en la línea base (revisión humana).")
    return "\n".join(lines)


# -------------------------------------------------------------------- main
def run(args: argparse.Namespace) -> dict:
    root = Path(args.root).resolve()
    if args.lockfile:
        rels = args.lockfile
        bad = unsupported(rels)
    else:
        rels = discover(root)
        bad = unsupported(_tracked(root))
    if bad:
        raise AuditError("lockfile de un ecosistema no soportado, no se puede auditar: " + ", ".join(bad))
    if not rels:
        raise AuditError("no se encontró ningún lockfile versionado que auditar")
    locks, unpinned = read_lockfiles(root, rels)
    queries = sorted({q for pk in locks.values() for q in pk})
    if args.offline:
        try:
            raw = json.loads(Path(args.offline).read_text(encoding="utf-8"))
            batch, vulns = raw["batch"], raw["vulns"]
        except (OSError, ValueError, KeyError, TypeError) as exc:
            raise AuditError(f"respuesta offline ilegible: {exc}") from exc
        if not isinstance(vulns, dict):
            raise AuditError("respuesta offline: «vulns» no es un objeto")
        source = "offline"
    else:
        batch, vulns = query_online(queries)
        source = "osv.dev"
        if args.record:
            try:
                Path(args.record).write_text(json.dumps({"batch": batch, "vulns": vulns}, indent=1), encoding="utf-8")
            except OSError as exc:
                raise AuditError(f"no se pudo guardar --record {args.record}: {exc}") from exc
    return build_report(locks, batch, vulns, queries, source, unpinned)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=".", help="raíz del repo (por defecto el cwd)")
    ap.add_argument("--lockfile", action="append", help="fichero relativo a --root; omite el descubrimiento (repetible)")
    ap.add_argument("--offline", metavar="RESPUESTA.json", help="usa una respuesta grabada, sin red")
    ap.add_argument("--record", metavar="FICHERO", help="guarda la respuesta de OSV (modo en línea)")
    ap.add_argument("--format", choices=("table", "json"), default="table")
    ap.add_argument("--list", action="store_true", help="solo lista los lockfiles descubiertos")
    ap.add_argument("--fail-on", choices=sorted(FAIL_ON_RANK), help="gate: sale 1 ante avisos de esta severidad o peor")
    ap.add_argument("--baseline", metavar="EXCEPCIONES.json", help="gate: línea base de excepciones (obligatoria con --fail-on)")
    ap.add_argument("--ratchet-base", metavar="REF", help="gate: ref de git cuya línea base solo puede encoger "
                    "(una excepción nueva o una caducidad ampliada sale 1)")
    ap.add_argument("--today", metavar="AAAA-MM-DD", help="fecha para la caducidad de excepciones (por defecto hoy, UTC)")
    args = ap.parse_args(argv)
    if args.fail_on and not args.baseline:
        ap.error("--fail-on exige --baseline")
    if args.ratchet_base and not args.fail_on:
        ap.error("--ratchet-base exige --fail-on")
    prefix = "ERROR: el gate de dependencias falla cerrado, no se pudo auditar: " if args.fail_on else "ERROR: "
    try:
        if args.list:
            print("\n".join(discover(Path(args.root).resolve())))
            return 0
        gate = None
        if args.fail_on:
            try:
                today = date.fromisoformat(args.today) if args.today else datetime.now(timezone.utc).date()
            except ValueError as exc:
                raise AuditError(f"--today no es AAAA-MM-DD: {args.today!r}") from exc
            exceptions = load_baseline(Path(args.baseline), today=today, root=Path(args.root).resolve())
            ratchet = None
            if args.ratchet_base:
                base = load_ratchet_base(Path(args.root).resolve(), Path(args.baseline), args.ratchet_base)
                ratchet = apply_ratchet(exceptions, base, args.ratchet_base)
        rep = run(args)
        if args.fail_on:
            gate = rep["gate"] = apply_gate(rep, exceptions, args.fail_on, today, ratchet)
    except AuditError as exc:
        print(f"{prefix}{exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # noqa: BLE001 — contrato: cualquier fallo imprevisto es «no se pudo auditar»
        print(f"{prefix}error inesperado, auditoría no fiable: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2
    if args.format == "json":
        print(json.dumps(rep, indent=2, ensure_ascii=False))
    else:
        print(render_table(rep) + (render_gate(gate) if gate else ""))
    return 1 if gate and gate["result"] == "bloquea" else 0


if __name__ == "__main__":
    sys.exit(main())
