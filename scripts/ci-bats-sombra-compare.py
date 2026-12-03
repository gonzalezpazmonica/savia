#!/usr/bin/env python3
"""Compara el job «BATS Hook Tests» (ci.yml) con el piloto en sombra (bats-sombra.yml) sobre el mismo SHA.

Uso: python3 scripts/ci-bats-sombra-compare.py <sha> [--repo owner/repo] [--fixture DIR]

Lee de la API de GitHub (gh api) los runs de ese SHA, sus jobs y sus logs, y escribe en stdout un informe en
Markdown con:
  - pruebas ejecutadas en cada flujo (líneas TAP de bats y resultados de unittest), y las que solo están en uno;
  - veredicto de cada flujo y si coinciden;
  - tiempo de pared (del primer arranque al último final) y minutos de runner (suma de duraciones; también
    redondeando cada job al minuto, como factura GitHub).
Lo que no se puede medir (run sin terminar, log caducado, job ausente) sale como «NO VERIFICADO», nunca como cero.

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

TS = re.compile(r"^\d{4}-\d\d-\d\dT[\d:.]+Z ")
TAP = re.compile(r"^(not ok|ok) \d+ (.*?)(?: # (skip|SKIP).*)?$")
UNIT = re.compile(r"^(test\w*) \(([\w.]+)\)(?: .*?)? \.\.\. (ok|FAIL|ERROR|skipped.*)$")
PRETTY = re.compile(r"^\s*(?:(✓|✗) (.+)|- (.+) \(skipped.*\))$")
SUITE = re.compile(r"^SOMBRA-SUITE (\S+)$")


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


def t(s: str | None) -> datetime | None:
    return datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def dur(job: dict) -> float | None:
    a, b = t(job.get("started_at")), t(job.get("completed_at"))
    return (b - a).total_seconds() if a and b else None


def pruebas(log: str) -> tuple[collections.Counter, collections.Counter, list[str]]:
    """Devuelve (resultado por prueba, recuento por resultado, suites marcadas por la sombra)."""
    por_prueba: collections.Counter = collections.Counter()
    totales: collections.Counter = collections.Counter()
    suites: list[str] = []
    for raw in log.splitlines():
        line = TS.sub("", raw).rstrip()
        if m := SUITE.match(line):
            suites.append(m.group(1))
            continue
        if m := TAP.match(line):
            res = "skip" if m.group(3) else ("fail" if m.group(1) == "not ok" else "ok")
            por_prueba[(f"bats: {m.group(2)}", res)] += 1
            totales[res] += 1
            continue
        if m := PRETTY.match(line):
            res = {"✓": "ok", "✗": "fail", None: "skip"}[m.group(1)]
            por_prueba[(f"bats: {m.group(2) or m.group(3)}", res)] += 1
            totales[res] += 1
            continue
        if m := UNIT.match(line):
            r = m.group(3)
            res = "ok" if r == "ok" else ("skip" if r.startswith("skipped") else "fail")
            por_prueba[(f"unittest: {m.group(2)}.{m.group(1)}", res)] += 1
            totales[res] += 1
    return por_prueba, totales, suites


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


FALLO = {"failure", "timed_out", "startup_failure", "action_required"}


def veredicto(jobs: list[dict]) -> str:
    """éxito | fallo | cancelación | ausente | NO VERIFICADO (motivo)."""
    if not jobs:
        return "ausente"
    if any(j.get("status") != "completed" for j in jobs):
        return "NO VERIFICADO (en curso)"
    cs = {j.get("conclusion") for j in jobs}
    if "cancelled" in cs:
        return "cancelación"
    if cs & FALLO:
        return "fallo"
    if cs <= {"success", "skipped"}:
        return "éxito"
    return f"NO VERIFICADO (conclusión {sorted(str(c) for c in cs - {'success', 'skipped'})})"


def informe(sha: str, fuente: Fuente) -> tuple[str, int]:
    runs = [r for r in fuente.runs(sha) if str(r.get("head_sha", "")).startswith(sha)]
    ci = [r for r in runs if r.get("name") == CI_WORKFLOW and r.get("event") == "pull_request"]
    sb = [r for r in runs if r.get("name") == SOMBRA_WORKFLOW]
    ci, sb = (max(ci, key=lambda r: r["id"]) if ci else None), (max(sb, key=lambda r: r["id"]) if sb else None)

    ci_jobs = [j for j in fuente.jobs(ci["id"]) if j.get("name") == CI_JOB] if ci else []
    sb_jobs = [j for j in fuente.jobs(sb["id"]) if j.get("name", "").startswith(SOMBRA_PREFIX)] if sb else []

    out = [f"# Comparación BATS Hook Tests frente a sombra — `{sha}`", ""]
    out.append(f"- Run actual (ci.yml): {ci['html_url'] if ci else 'NO VERIFICADO (sin run)'}")
    out.append(f"- Run sombra (bats-sombra.yml): {sb['html_url'] if sb else 'NO VERIFICADO (sin run)'}")
    out.append("")

    ci_v, sb_v = veredicto(ci_jobs), veredicto(sb_jobs)
    ci_min, ci_fact = minutos(ci_jobs)
    sb_min, sb_fact = minutos(sb_jobs)
    out += ["| medida | actual | sombra |", "|---|---|---|",
            f"| veredicto | {ci_v} | {sb_v} |",
            f"| jobs | {len(ci_jobs)} | {len(sb_jobs)} |",
            f"| tiempo de pared (min) | {pared(ci_jobs)} | {pared(sb_jobs)} |",
            f"| minutos de runner (suma exacta) | {ci_min} | {sb_min} |",
            f"| minutos de runner (redondeo por job) | {ci_fact} | {sb_fact} |"]
    # Solo es comparable un veredicto de pruebas terminado en los dos flujos (éxito o fallo).
    if ci_v in ("éxito", "fallo") and sb_v in ("éxito", "fallo"):
        coincide = "sí" if ci_v == sb_v else "NO"
    else:
        coincide = f"NO VERIFICADO (actual: {ci_v}; sombra: {sb_v})"
    out += ["", f"**Veredicto coincide:** {coincide}", ""]

    if sb_jobs:
        out += ["## Jobs de la sombra", "", "| job | resultado | duración (min) |", "|---|---|---|"]
        for j in sorted(sb_jobs, key=lambda j: j["name"]):
            d = dur(j)
            out.append(f"| {j['name']} | {j.get('conclusion') or j.get('status')} | {'NO VERIFICADO' if d is None else f'{d / 60:.1f}'} |")
        out.append("")

    def recoger(jobs: list[dict]) -> tuple[collections.Counter, collections.Counter, list[str], bool]:
        pp, tt, ss, ok = collections.Counter(), collections.Counter(), [], True
        for j in jobs:
            lg = fuente.log(j["id"])
            if lg is None:
                ok = False
                continue
            a, b, c = pruebas(lg)
            pp.update(a); tt.update(b); ss += c
        return pp, tt, ss, ok and bool(jobs)

    ci_p, ci_t, _, ci_ok = recoger(ci_jobs)
    sb_p, sb_t, sb_s, sb_ok = recoger(sb_jobs)
    out += ["## Pruebas ejecutadas", ""]
    if not (ci_ok and sb_ok):
        out.append("NO VERIFICADO: falta el log de algún job (sin terminar, caducado o sin permiso).")
        rc = 3
    else:
        out += ["| resultado | actual | sombra |", "|---|---|---|"]
        for k in ("ok", "fail", "skip"):
            out.append(f"| {k} | {ci_t[k]} | {sb_t[k]} |")
        solo_ci = ci_p - sb_p
        solo_sb = sb_p - ci_p
        out += ["", f"Suites marcadas por la sombra: {len(sb_s)}.", "",
                f"**Mismo conjunto de pruebas y resultados:** {'sí' if not solo_ci and not solo_sb else 'NO'}", ""]
        for titulo, dif in (("Solo en el job actual", solo_ci), ("Solo en la sombra", solo_sb)):
            if dif:
                out.append(f"### {titulo} ({sum(dif.values())})")
                out += [f"- {n} → {r} ×{c}" for (n, r), c in sorted(dif.items())[:200]]
                out.append("")
        rc = 0 if coincide == "sí" and not solo_ci and not solo_sb else 1
    if coincide.startswith("NO VERIFICADO"):
        rc = 3
    return "\n".join(out) + "\n", rc


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("sha")
    ap.add_argument("--repo", default="gonzalezpazmonica/savia")
    ap.add_argument("--fixture", type=Path)
    a = ap.parse_args()
    if not re.fullmatch(r"[0-9a-f]{7,40}", a.sha):
        print("ERROR: sha no válido", file=sys.stderr)
        return 2
    texto, rc = informe(a.sha, Fuente(a.repo, a.fixture))
    sys.stdout.write(texto)
    return rc


if __name__ == "__main__":
    sys.exit(main())
