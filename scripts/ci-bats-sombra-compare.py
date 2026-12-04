#!/usr/bin/env python3
"""Compara el job «BATS Hook Tests» (ci.yml) con el piloto en sombra (bats-sombra.yml) sobre el mismo SHA.

Uso: python3 scripts/ci-bats-sombra-compare.py <sha completo de 40 caracteres; con --fixture basta un prefijo> [--repo owner/repo] [--fixture DIR] [--raiz DIR]

Lee de la API de GitHub (gh api) los runs de ese SHA, sus jobs (con sus pasos) y sus logs, y escribe en stdout un
informe en Markdown:
  - veredicto de cada flujo: éxito, fallo, cancelación, omitido, ausente o NO VERIFICADO (en curso);
  - evidencia: la sombra debe tener todos sus jobs (selección, los grupos de la matriz del workflow y veredicto); cada job debe tener
    todas las etapas que su workflow prevé para él; cada grupo b debe ejecutar exactamente lo que el plan le
    asignó (vacío solo si el plan dice 0) y cada suite debe dejar resultados reconocibles;
  - pruebas ejecutadas en cada flujo (TAP de bats y unittest) y las que solo están en uno;
  - tiempo de pared y minutos de runner (suma exacta y redondeo por job, como factura GitHub).
Las etapas esperadas salen de los workflows del árbol (--raiz), no de una lista copiada.
Lo que falta o no se puede interpretar sale como «NO VERIFICADO» con su motivo, nunca como éxito ni como cero.

Código de salida: 0 equivalentes · 1 diferencia verificada · 3 NO VERIFICADO · 2 uso incorrecto.
--fixture DIR lee runs.json, jobs-<run_id>.json y log-<job_id>.txt de un directorio, para los tests sin red.
"""
from __future__ import annotations

import argparse
import collections
import json
import math
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

CI_WORKFLOW = "CI"
CI_JOB = "BATS Hook Tests"
SOMBRA_WORKFLOW = "BATS sombra (piloto)"
SOMBRA_PREFIX = "BATS sombra / "
AUTOTEST_JOB = "Piloto sombra / autotest"  # fuera de los jobs comparados: se informa aparte y suma al coste del piloto
# Los grupos salen de la matriz del workflow (grupo: [...]), así que el comparador sigue al reparto vigente
# (fijos o fijos-a/fijos-b, post y b0..bN) sin lista copiada. «selección» y «veredicto» son jobs propios.

TS = re.compile(r"^\d{4}-\d\d-\d\dT[\d:.]+Z ")
TAP = re.compile(r"^(not ok|ok) \d+ (.*?)(?: # (skip|SKIP).*)?$")
TAP_PLAN = re.compile(r"^1\.\.(\d+)$")
UNIT = re.compile(r"^(test\w*) \(([\w.]+)\)(?: .*?)? \.\.\. (ok|FAIL|ERROR|skipped.*)$")
PRETTY = re.compile(r"^\s*(?:(✓|✗) (.+)|- (.+) \(skipped.*\))$")
SUITE = re.compile(r"^SOMBRA-SUITE (\S+)$")
MODO = re.compile(r"^SOMBRA-MODO (FULL|dinamico)$")
PLAN = re.compile(r"^SOMBRA-PLAN (b\d+) (\S+)$")
PLAN_TOTAL = re.compile(r"^SOMBRA-PLAN-TOTAL (b\d+) (\d+)$")
HEAD_IS = re.compile(r"HEAD is now at ([0-9a-f]{7,40})\b")
# Etapas de ci.yml que la sombra sustituye por diseño: la ejecución de suites (dinámica o FULL) la hacen los grupos bN
# y las subidas de artefactos no tienen consumidor en el piloto. Cualquier otra etapa debe estar en algún job.
SUSTITUIDAS = ("Run selected BATS tests (dynamic)", "Run full BATS test suite (fallback)")
FALLO = {"failure", "timed_out", "startup_failure", "action_required"}


# ── Etapas esperadas, leídas de los workflows ────────────────────────────────────────────────────────────────

def pasos_job(texto: str, clave: str) -> list[tuple[str, str | None]]:
    """(nombre, condición if) de cada paso del job <clave> de un workflow, en orden."""
    lineas = texto.splitlines()
    try:
        ini = lineas.index(f"  {clave}:")
    except ValueError:
        return []
    pasos: list[list] = []
    for ln in lineas[ini + 1:]:
        if re.match(r"^  [A-Za-z0-9_-]+:\s*$", ln):
            break
        if m := re.match(r"^      - name: (.+)$", ln):
            pasos.append([m.group(1).strip().strip('"').strip("'"), None])
        elif (m := re.match(r"^        if: (.+)$", ln)) and pasos:
            pasos[-1][1] = m.group(1).strip()
    return [(n, c) for n, c in pasos]


def esperados_ci(texto: str, modo: str) -> tuple[list[str], list[str]]:
    out, raras = [], []
    for nombre, cond in pasos_job(texto, "bats-tests"):
        if cond in (None, "always()"):
            out.append(nombre)
        elif cond == "steps.select.outputs.tests != 'FULL'":
            if modo == "dinamico":
                out.append(nombre)
        elif cond == "steps.select.outputs.tests == 'FULL'":
            if modo == "FULL":
                out.append(nombre)
        else:
            raras.append(f"condición no interpretable en ci.yml: {nombre}: {cond}")
    return out, raras


def grupos_matriz(texto: str) -> list[str]:
    """Grupos de la matriz del job «grupo» de bats-sombra.yml, en orden."""
    m = re.search(r"^\s+grupo: \[([^\]]+)\]\s*$", texto, re.M)
    return [g.strip() for g in m.group(1).split(",")] if m else []


def cumple(cond: str, grupo: str) -> bool | None:
    """Evalúa una condición if de los pasos de la sombra; None si no sabe interpretarla.
    Admite átomos «matrix.grupo ==/!= 'x'» y startsWith(matrix.grupo, 'x'), unidos con && y ||."""
    def atomo(a: str) -> bool | None:
        a = a.strip()
        if m := re.fullmatch(r"matrix\.grupo == '([\w-]+)'", a):
            return grupo == m.group(1)
        if m := re.fullmatch(r"matrix\.grupo != '([\w-]+)'", a):
            return grupo != m.group(1)
        if m := re.fullmatch(r"startsWith\(matrix\.grupo, '(\w+)'\)", a):
            return grupo.startswith(m.group(1))
        return None
    total = False
    for alt in cond.split("||"):
        vals = [atomo(a) for a in alt.split("&&")]
        if any(v is None for v in vals):
            return None
        total = total or all(vals)
    return total


def esperados_sombra(texto: str, grupo: str) -> tuple[list[str], list[str]]:
    clave = {"selección": "plan", "veredicto": "veredicto"}.get(grupo, "grupo")
    out, raras = [], []
    for nombre, cond in pasos_job(texto, clave):
        ok = True if cond is None else cumple(cond, grupo)
        if ok is None:
            raras.append(f"condición no interpretable en bats-sombra.yml: {nombre}: {cond}")
            continue
        if ok:
            out.append(nombre)
    return out, raras


# ── Acceso a GitHub (o a un fixture) ─────────────────────────────────────────────────────────────────────────

class Fuente:
    def __init__(self, repo: str, fixture: Path | None):
        self.repo, self.fixture = repo, fixture

    def _gh(self, path: str) -> str | None:
        try:
            return subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout
        except (subprocess.CalledProcessError, FileNotFoundError):
            return None

    def runs(self, sha: str) -> list[dict]:
        if self.fixture:
            return json.loads((self.fixture / "runs.json").read_text())["workflow_runs"]
        out = self._gh(f"repos/{self.repo}/actions/runs?head_sha={sha}&per_page=100")
        return json.loads(out)["workflow_runs"] if out else []

    def run(self, run_id: int) -> dict | None:
        if self.fixture:
            return next((r for r in self.runs("") if r.get("id") == run_id), None)
        out = self._gh(f"repos/{self.repo}/actions/runs/{run_id}")
        return json.loads(out) if out else None

    def jobs(self, run_id: int) -> list[dict]:
        if self.fixture:
            p = self.fixture / f"jobs-{run_id}.json"
            return json.loads(p.read_text())["jobs"] if p.exists() else []
        out = self._gh(f"repos/{self.repo}/actions/runs/{run_id}/jobs?per_page=100")
        return json.loads(out)["jobs"] if out else []

    def log(self, job_id: int) -> str | None:
        if self.fixture:
            p = self.fixture / f"log-{job_id}.txt"
            return p.read_text() if p.exists() else None
        return self._gh(f"repos/{self.repo}/actions/jobs/{job_id}/logs")


# ── Lectura de logs ──────────────────────────────────────────────────────────────────────────────────────────

def limpias(log: str) -> list[str]:
    return [TS.sub("", raw).rstrip() for raw in log.splitlines()]


def resultado(line: str) -> tuple[str, str] | None:
    if m := TAP.match(line):
        return f"bats: {m.group(2)}", "skip" if m.group(3) else ("fail" if m.group(1) == "not ok" else "ok")
    if m := PRETTY.match(line):
        return f"bats: {m.group(2) or m.group(3)}", {"✓": "ok", "✗": "fail", None: "skip"}[m.group(1)]
    if m := UNIT.match(line):
        r = m.group(3)
        return f"unittest: {m.group(2)}.{m.group(1)}", "ok" if r == "ok" else ("skip" if r.startswith("skipped") else "fail")
    return None


def pruebas(log: str) -> tuple[collections.Counter, collections.Counter]:
    por_prueba: collections.Counter = collections.Counter()
    totales: collections.Counter = collections.Counter()
    for line in limpias(log):
        if r := resultado(line):
            por_prueba[r] += 1
            totales[r[1]] += 1
    return por_prueba, totales


def suites_ejecutadas(log: str) -> list[tuple[str, int | None, int, bool]]:
    """Por cada SOMBRA-SUITE: (ruta, tests anunciados en «1..N» o None, resultados vistos, algún fallo)."""
    out: list[list] = []
    for line in limpias(log):
        if m := SUITE.match(line):
            out.append([m.group(1), None, 0, False])
        elif out:
            if (m := TAP_PLAN.match(line)) and out[-1][1] is None:
                out[-1][1] = int(m.group(1))
            elif r := resultado(line):
                out[-1][2] += 1
                out[-1][3] |= r[1] == "fail"
            elif line.startswith("FAIL"):
                out[-1][3] = True
    return [tuple(x) for x in out]


def plan_de(log: str) -> tuple[str | None, dict[str, list[str]], dict[str, int]]:
    modo, asign, tot = None, collections.defaultdict(list), {}
    for line in limpias(log):
        if m := MODO.match(line):
            modo = m.group(1)
        elif m := PLAN.match(line):
            asign[m.group(1)].append(m.group(2))
        elif m := PLAN_TOTAL.match(line):
            tot[m.group(1)] = int(m.group(2))
    return modo, dict(asign), tot


# ── Evaluación ───────────────────────────────────────────────────────────────────────────────────────────────

def t(s: str | None) -> datetime | None:
    return datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def dur(job: dict) -> float | None:
    a, b = t(job.get("started_at")), t(job.get("completed_at"))
    return (b - a).total_seconds() if a and b else None


def estado_job(job: dict | None) -> str:
    if job is None:
        return "ausente"
    if job.get("status") != "completed":
        return "en curso"
    c = job.get("conclusion")
    if c == "skipped":
        return "omitido"
    if c == "cancelled":
        return "cancelación"
    if c in FALLO:
        return "fallo"
    if c == "success":
        return "éxito"
    return f"conclusión {c}"


def etapas(job: dict, esperadas: list[str], etiqueta: str) -> list[str]:
    """Incidencias de etapas: en un job verde, todas las esperadas en success; en uno rojo, las anteriores al
    primer paso fallido en success y al menos un paso fallido."""
    pasos = {s.get("name"): s.get("conclusion") for s in job.get("steps") or []}
    inc = []
    est = estado_job(job)
    if est == "éxito":
        for e in esperadas:
            c = pasos.get(e)
            if c != "success":
                inc.append(f"{etiqueta}: etapa «{e}» {'ausente' if c is None else c}")
    elif est == "fallo":
        if not any(c in FALLO for c in pasos.values()):
            inc.append(f"{etiqueta}: job en fallo sin ningún paso fallido")
        for e in esperadas:
            c = pasos.get(e)
            if c in FALLO:
                break
            if c != "success":
                inc.append(f"{etiqueta}: etapa «{e}» {'ausente' if c is None else c} antes del fallo")
    return inc


def veredicto_sombra(estados: dict[str, str]) -> str:
    falta = [g for g, e in estados.items() if e == "ausente"]
    if falta:
        return f"ausente ({', '.join(falta)})"
    if any(e == "en curso" for e in estados.values()):
        return "NO VERIFICADO (en curso)"
    om = [g for g, e in estados.items() if e == "omitido"]
    if om:
        return f"omitido ({', '.join(om)})"
    vals = set(estados.values())
    if "cancelación" in vals:
        return "cancelación"
    if "fallo" in vals:
        return "fallo"
    if vals == {"éxito"}:
        return "éxito"
    return f"NO VERIFICADO ({sorted(vals)})"


def minutos(jobs: list[dict]) -> tuple[str, str]:
    ds = [dur(j) for j in jobs]
    if not ds or any(d is None for d in ds):
        return "NO VERIFICADO", "NO VERIFICADO"
    return f"{sum(ds) / 60:.1f}", str(sum(max(1, math.ceil(d / 60)) for d in ds))


def pared(jobs: list[dict]) -> str:
    ini = [t(j.get("started_at")) for j in jobs]
    fin = [t(j.get("completed_at")) for j in jobs]
    if not jobs or any(x is None for x in ini + fin):
        return "NO VERIFICADO"
    return f"{(max(fin) - min(ini)).total_seconds() / 60:.1f}"


def probado(log: str | None) -> str | None:
    """SHA que dejó el checkout del job (línea «HEAD is now at …»), o None si el log no lo trae."""
    for line in limpias(log or ""):
        if m := HEAD_IS.search(line):
            return m.group(1)
    return None


def informe(sha: str, fuente: Fuente, raiz: Path, run_ci: int | None = None, run_sb: int | None = None) -> tuple[str, int]:
    ci_wf = (raiz / ".github/workflows/ci.yml").read_text()
    sb_wf = (raiz / ".github/workflows/bats-sombra.yml").read_text()
    grupos = grupos_matriz(sb_wf)
    JOBS_SOMBRA = ["selección"] + grupos + ["veredicto"]
    GRUPOS_B = [g for g in grupos if re.fullmatch(r"b\d+", g)]
    GRUPOS_FIJOS = [g for g in grupos if g.startswith("fijos")]

    runs = [r for r in fuente.runs(sha) if str(r.get("head_sha", "")).startswith(sha)]
    ci = [r for r in runs if r.get("name") == CI_WORKFLOW and r.get("event") == "pull_request"]
    # Por SHA solo cuentan los runs de pull_request: un despacho manual (que prueba otro SHA) comparte head_sha con
    # la rama del piloto y se elige únicamente con --run-sombra.
    sb = [r for r in runs if r.get("name") == SOMBRA_WORKFLOW and r.get("event") == "pull_request"]
    ci, sb = (max(ci, key=lambda r: r["id"]) if ci else None), (max(sb, key=lambda r: r["id"]) if sb else None)
    cruzado = run_ci is not None or run_sb is not None  # runs elegidos por id, sin compartir head_sha
    if run_ci is not None:
        ci = fuente.run(run_ci)
    if run_sb is not None:
        sb = fuente.run(run_sb)

    ci_job = next((j for j in fuente.jobs(ci["id"]) if j.get("name") == CI_JOB), None) if ci else None
    sb_todos = fuente.jobs(sb["id"]) if sb else []
    sb_all = [j for j in sb_todos if j.get("name", "").startswith(SOMBRA_PREFIX)]
    autotest = next((j for j in sb_todos if j.get("name") == AUTOTEST_JOB), None)
    sb_jobs = {g: next((j for j in sb_all if j["name"] == SOMBRA_PREFIX + g), None) for g in JOBS_SOMBRA}

    inc: list[str] = []
    # Verde estricto: la matriz vigente debe prever grupos fijos y de selección, y el run no puede traer jobs que
    # ella no prevea (un run de otra versión del workflow, o una matriz recortada, no da verde por casualidad).
    if not GRUPOS_FIJOS:
        inc.append("la matriz de bats-sombra.yml queda sin grupos fijos")
    if not GRUPOS_B:
        inc.append("la matriz de bats-sombra.yml queda sin grupos de selección (bN)")
    if ci_job is None:
        inc.append("job actual ausente")
    inc += [f"job de la sombra ausente: {g}" for g, j in sb_jobs.items() if j is None]
    previstos = {SOMBRA_PREFIX + g for g in JOBS_SOMBRA}
    inc += [f"job inesperado en el run de la sombra: {j['name']}" for j in sb_all if j["name"] not in previstos]
    logs: dict[str, str | None] = {}
    for g, j in [("actual", ci_job)] + list(sb_jobs.items()):
        if j is not None and j.get("status") == "completed":
            logs[g] = fuente.log(j["id"])
            if logs[g] is None:
                inc.append(f"{g}: log no disponible (caducado o sin permiso)")

    # Modo: lo fija el plan de la sombra; el job actual debe haber corrido el mismo.
    modo, asign, tot = plan_de(logs.get("selección") or "")
    if sb_jobs["selección"] is not None and logs.get("selección") is not None:
        if modo is None:
            inc.append("selección: el log no trae SOMBRA-MODO")
        for b in GRUPOS_B:
            if b not in tot:
                inc.append(f"selección: el plan no acredita el reparto de {b}")
            elif tot[b] != len(asign.get(b, [])):
                inc.append(f"selección: {b} anuncia {tot[b]} suites y lista {len(asign.get(b, []))}")

    sha_ci, sha_sb = probado(logs.get("actual")), probado(logs.get("selección"))
    if cruzado:
        if not (sha_ci and sha_sb):
            inc.append("los runs no comparten head_sha y no se puede acreditar el SHA probado en alguno de los logs")
        elif not (sha_ci.startswith(sha_sb) or sha_sb.startswith(sha_ci)):
            inc.append(f"los dos flujos probaron SHA distintos ({sha_ci[:9]} y {sha_sb[:9]})")

    ci_est = estado_job(ci_job)
    if ci_job is not None and modo:
        esp, raras = esperados_ci(ci_wf, modo)
        inc += raras + etapas(ci_job, esp, "actual")
    if modo:
        # Cobertura: toda etapa de ci.yml debe estar prevista en algún job de la sombra, o una matriz recortada
        # (con un run coherente con ella) daría verde habiendo dejado de ejecutar parte del trabajo.
        prevista = {n for g in JOBS_SOMBRA for n in esperados_sombra(sb_wf, g)[0]}
        for e in esperados_ci(ci_wf, modo)[0]:
            if e not in prevista and e not in SUSTITUIDAS and not e.startswith("Upload "):
                inc.append(f"etapa de ci.yml sin cubrir en la sombra: {e}")
    elif ci_job is not None and ci_est in ("éxito", "fallo"):
        inc.append("actual: sin modo del plan no se pueden fijar sus etapas esperadas")
    if logs.get("actual") is not None and not pruebas(logs["actual"])[1]:
        inc.append("actual: log presente pero sin resultados de pruebas reconocibles")

    estados = {g: estado_job(j) for g, j in sb_jobs.items()}
    for g, j in sb_jobs.items():
        if j is None:
            continue
        esp, raras = esperados_sombra(sb_wf, g)
        inc += raras + etapas(j, esp, g)
        lg = logs.get(g)
        if lg is None:
            continue
        if g in GRUPOS_FIJOS and not pruebas(lg)[1]:
            inc.append(f"{g}: log presente pero sin resultados de pruebas reconocibles")
        if g in GRUPOS_B and estados[g] in ("éxito", "fallo") and g in tot:
            hechas = suites_ejecutadas(lg)
            rutas = [h[0] for h in hechas]
            plan_g = asign.get(g, [])
            if estados[g] == "éxito" and rutas != plan_g:
                inc.append(f"{g}: ejecutó {len(rutas)} suites y el plan le asignó {len(plan_g)} (o en otro orden)")
            if estados[g] == "fallo" and rutas != plan_g[:len(rutas)]:
                inc.append(f"{g}: las suites ejecutadas no siguen el plan")
            for ruta, anunciadas, vistas, _ in hechas:
                if anunciadas is None or anunciadas != vistas:
                    inc.append(f"{g}: suite {ruta} sin resultados reconocibles "
                               f"(anunciadas {anunciadas if anunciadas is not None else '—'}, vistas {vistas})")

    sb_v = veredicto_sombra(estados)
    ci_v = "NO VERIFICADO (en curso)" if ci_est == "en curso" else ci_est

    comparable = ci_v in ("éxito", "fallo") and sb_v in ("éxito", "fallo")
    if comparable and not inc:
        coincide = "sí" if ci_v == sb_v else "NO"
    else:
        motivo = [] if comparable else [f"actual: {ci_v}; sombra: {sb_v}"]
        coincide = f"NO VERIFICADO ({'; '.join(motivo + ([f'{len(inc)} incidencias de evidencia'] if inc else []))})"

    sb_list = [j for j in sb_jobs.values() if j is not None]
    out = [f"# Comparación BATS Hook Tests frente a sombra — `{sha}`", ""]
    out.append(f"- Run actual (ci.yml): {ci['html_url'] if ci else 'NO VERIFICADO (sin run)'}")
    out.append(f"- Run sombra (bats-sombra.yml): {sb['html_url'] if sb else 'NO VERIFICADO (sin run)'}")
    out.append(f"- Modo de selección: {modo or 'NO VERIFICADO'}")
    if cruzado:
        mismo = bool(sha_ci and sha_sb and (sha_ci.startswith(sha_sb) or sha_sb.startswith(sha_ci)))
        out.append(f"- SHA probado (línea «HEAD is now at» del checkout): actual {sha_ci or 'NO VERIFICADO'}; "
                   f"sombra {sha_sb or 'NO VERIFICADO'}; mismo SHA probado: {'sí' if mismo else 'NO VERIFICADO'}")
    out.append("")
    ci_min, ci_fact = minutos([ci_job] if ci_job else [])
    sb_min, sb_fact = minutos(sb_list if len(sb_list) == len(JOBS_SOMBRA) else [])
    out += ["| medida | actual | sombra |", "|---|---|---|",
            f"| veredicto | {ci_v} | {sb_v} |",
            f"| jobs | {1 if ci_job else 0} | {len(sb_list)} de {len(JOBS_SOMBRA)} |",
            f"| tiempo de pared (min) | {pared([ci_job] if ci_job else [])} | {pared(sb_list if len(sb_list) == len(JOBS_SOMBRA) else [])} |",
            f"| minutos de runner (suma exacta) | {ci_min} | {sb_min} |",
            f"| minutos de runner (redondeo por job) | {ci_fact} | {sb_fact} |"]
    out += ["", f"**Veredicto coincide:** {coincide}", ""]

    # Autotest del piloto: no entra en la comparación, pero cuenta en el coste total del piloto.
    a_min, a_fact = minutos([autotest] if autotest else [])
    a_est = estado_job(autotest)
    if autotest and a_min != "NO VERIFICADO" and sb_min != "NO VERIFICADO":
        tot_min, tot_fact = f"{float(sb_min) + float(a_min):.1f}", str(int(sb_fact) + int(a_fact))
    else:
        tot_min = tot_fact = "NO VERIFICADO"
    out += ["## Coste del piloto", "", "| medida | minutos exactos | minutos redondeados por job |", "|---|---|---|",
            f"| {len(JOBS_SOMBRA)} jobs comparados | {sb_min} | {sb_fact} |",
            f"| autotest ({a_est}) | {a_min} | {a_fact} |",
            f"| coste total del piloto = {len(JOBS_SOMBRA)} jobs comparados + autotest | {tot_min} | {tot_fact} |"]
    if autotest and autotest.get("html_url"):
        out.append(f"\nJob autotest: {autotest['html_url']}")
    out.append("")

    out += ["## Jobs de la sombra", "", "| job | estado | duración (min) |", "|---|---|---|"]
    for g, j in sb_jobs.items():
        d = dur(j) if j else None
        out.append(f"| {g} | {estados[g]} | {'—' if d is None else f'{d / 60:.1f}'} |")
    out.append("")

    out += ["## Evidencia", ""]
    out += [f"- NO VERIFICADO: {i}" for i in inc] if inc else ["Sin incidencias: todos los jobs, etapas y suites esperados tienen evidencia interpretable."]
    out.append("")

    out += ["## Pruebas ejecutadas", ""]
    sb_test_logs = [logs.get(g) for g in GRUPOS_FIJOS + GRUPOS_B]
    if logs.get("actual") is None or any(lg is None for lg in sb_test_logs):
        out.append("NO VERIFICADO: falta el log del job actual o de algún grupo con pruebas.")
        mismas = None
    else:
        ci_p, ci_t = pruebas(logs["actual"])
        sb_p, sb_t = collections.Counter(), collections.Counter()
        for lg in sb_test_logs:
            a, b = pruebas(lg)
            sb_p.update(a); sb_t.update(b)
        out += ["| resultado | actual | sombra |", "|---|---|---|"]
        out += [f"| {k} | {ci_t[k]} | {sb_t[k]} |" for k in ("ok", "fail", "skip")]
        solo_ci, solo_sb = ci_p - sb_p, sb_p - ci_p
        mismas = not solo_ci and not solo_sb
        out += ["", f"**Mismo conjunto de pruebas y resultados:** {'sí' if mismas else 'NO'}", ""]
        for titulo, dif in (("Solo en el job actual", solo_ci), ("Solo en la sombra", solo_sb)):
            if dif:
                out.append(f"### {titulo} ({sum(dif.values())})")
                out += [f"- {n} → {r} ×{c}" for (n, r), c in sorted(dif.items())[:200]]
                out.append("")

    if coincide.startswith("NO VERIFICADO") or mismas is None:
        rc = 3
    else:
        rc = 0 if coincide == "sí" and mismas else 1
    out.append(f"**Equivalencia:** {'sí' if rc == 0 else ('NO' if rc == 1 else 'NO VERIFICADA')}")
    return "\n".join(out) + "\n", rc


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("sha")
    ap.add_argument("--repo", default="gonzalezpazmonica/savia")
    ap.add_argument("--fixture", type=Path)
    ap.add_argument("--run-ci", type=int, help="id del run de CI, si no comparte head_sha con la sombra")
    ap.add_argument("--run-sombra", type=int, help="id del run de la sombra, si no comparte head_sha con la CI")
    ap.add_argument("--raiz", type=Path, default=Path(__file__).resolve().parent.parent)
    a = ap.parse_args()
    if not re.fullmatch(r"[0-9a-f]{7,40}", a.sha):
        print("ERROR: sha no válido", file=sys.stderr)
        return 2
    if not a.fixture and len(a.sha) != 40:
        print("ERROR: sin --fixture hace falta el SHA completo (40 caracteres): la API de GitHub no casa SHA cortos", file=sys.stderr)
        return 2
    texto, rc = informe(a.sha, Fuente(a.repo, a.fixture), a.raiz, a.run_ci, a.run_sombra)
    sys.stdout.write(texto)
    return rc


if __name__ == "__main__":
    sys.exit(main())
