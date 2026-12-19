#!/usr/bin/env python3
"""
ci-duration-report.py — duración de CI por run, job y paso (SE-361).

Entrada: JSON {"repo": "o/r", "prs": [{number, mergedAt, runs: [run]}]} donde
cada run lleva los campos de la API de Actions (id, conclusion, run_started_at,
updated_at) y `jobs` (respuesta de actions/runs/<id>/jobs: name, started_at,
completed_at, steps[]). Lo produce `--collect` (gh api) o una fixture.

Salida: JSON o markdown con
  - por run: duración total, por job, job más lento (camino crítico);
  - por job y por paso: medianas;
  - resumen sobre las N últimas PR fusionadas: mediana de CI verde y camino crítico;
  - reparto preparación / suites fijas / selección / calidad del job BATS.

Ref: SE-361 — presupuesto de tiempo de CI.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import statistics
import subprocess
import sys
from pathlib import Path

BATS_JOB = "BATS Hook Tests"
CI_WORKFLOW = "CI"

# Categorías de pasos del job BATS; lo no clasificado son suites fijas de ci.yml.
CATEGORIES = [
    ("prep", re.compile(
        r"^(Set up job|Checkout|Setup Node|Install BATS|Set up Bun|Generate derived|"
        r"Derived generation|Upload regenerated|Post |Complete job|Generate BATS dependency map)")),
    ("select", re.compile(r"^(Select BATS|Run selected|Run full)")),
    ("quality", re.compile(
        r"^(Run test quality|Gate: Test Quality|Upload SPEC-200|Run coverage|"
        r"Run security|Run vulnerability|Run extended)")),
]


def _t(s: str | None) -> dt.datetime | None:
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def _secs(a: str | None, b: str | None) -> float | None:
    ta, tb = _t(a), _t(b)
    if ta is None or tb is None:
        return None
    return (tb - ta).total_seconds()


def _num(x: float) -> float | int:
    return int(x) if float(x).is_integer() else round(x, 2)


def _median(xs: list[float]) -> float | int:
    return _num(statistics.median(xs)) if xs else 0


def classify(step_name: str) -> str:
    name = step_name.strip('"')
    for cat, rx in CATEGORIES:
        if rx.match(name):
            return cat
    return "fixed"


def analyze_run(pr_number: int, run: dict) -> dict:
    jobs: dict[str, float] = {}
    steps: dict[str, float] = {}
    for j in run.get("jobs", []):
        d = _secs(j.get("started_at"), j.get("completed_at"))
        if d is None:
            continue
        jobs[j["name"]] = d
        if j["name"] == BATS_JOB:
            for s in j.get("steps", []):
                sd = _secs(s.get("started_at"), s.get("completed_at"))
                if sd is not None:
                    steps[s["name"]] = steps.get(s["name"], 0) + sd
    total = _secs(run.get("run_started_at"), run.get("updated_at")) or 0
    crit = max(jobs, key=jobs.get) if jobs else None
    return {
        "id": run["id"], "pr": pr_number, "conclusion": run.get("conclusion"),
        "total_s": _num(total), "jobs": {k: _num(v) for k, v in jobs.items()},
        "critical_job": crit, "bats_steps": {k: _num(v) for k, v in steps.items()},
    }


def build_report(data: dict, last: int) -> dict:
    prs = sorted(data.get("prs", []), key=lambda p: p.get("mergedAt") or "", reverse=True)[:last]
    runs = [analyze_run(p["number"], r) for p in prs for r in p.get("runs", [])
            if r.get("name", CI_WORKFLOW) == CI_WORKFLOW]
    green = [r for r in runs if r["conclusion"] == "success"]

    by_job: dict[str, list[float]] = {}
    by_step: dict[str, list[float]] = {}
    for r in green:
        for k, v in r["jobs"].items():
            by_job.setdefault(k, []).append(v)
        for k, v in r["bats_steps"].items():
            by_step.setdefault(k, []).append(v)
    jobs = {k: {"runs": len(v), "median_s": _median(v), "max_s": _num(max(v))}
            for k, v in sorted(by_job.items(), key=lambda kv: -statistics.median(kv[1]))}
    steps = {k: {"runs": len(v), "median_s": _median(v)}
             for k, v in sorted(by_step.items(), key=lambda kv: -statistics.median(kv[1]))}

    crit_job = next(iter(jobs), None)
    # Medianas del reparto: por run verde que tenga el job BATS con pasos.
    parts: dict[str, list[float]] = {k: [] for k in ("prep", "select", "quality", "fixed", "sum", "total")}
    for r in green:
        if not r["bats_steps"] or BATS_JOB not in r["jobs"]:
            continue
        acc = {"prep": 0.0, "select": 0.0, "quality": 0.0, "fixed": 0.0}
        for name, v in r["bats_steps"].items():
            acc[classify(name)] += v
        for k, v in acc.items():
            parts[k].append(v)
        parts["sum"].append(sum(acc.values()))
        parts["total"].append(r["jobs"][BATS_JOB])
    bats_split = {f"{k}_s": _median(parts[k]) for k in ("prep", "select", "quality", "fixed")}
    bats_split["steps_sum_s"] = _median(parts["sum"])
    bats_split["total_s"] = _median(parts["total"])
    tot = bats_split["total_s"] or 1
    bats_split["prep_pct"] = round(100 * bats_split["prep_s"] / tot, 1)
    bats_split["fixed_pct"] = round(100 * bats_split["fixed_s"] / tot, 1)

    walls = [r["total_s"] for r in green]
    summary = {
        "prs": len(prs), "runs": len(runs), "green_runs": len(green),
        "red_runs": sum(1 for r in runs if r["conclusion"] not in ("success", None)),
        "median_green_min": round(statistics.median(walls) / 60, 3) if walls else 0,
        "p90_green_min": round(sorted(walls)[int(len(walls) * 0.9)] / 60, 2) if walls else 0,
        "critical_path": {
            "job": crit_job,
            "median_s": jobs[crit_job]["median_s"] if crit_job else 0,
            "slowest_in_runs": sum(1 for r in green if r["critical_job"] == crit_job),
        },
    }
    return {"summary": summary, "runs": runs, "jobs": jobs, "steps": steps, "bats_split": bats_split}


def to_markdown(rep: dict) -> str:
    s, sp = rep["summary"], rep["bats_split"]
    cp = s["critical_path"]
    out = [
        f"# Duración de CI — últimas {s['prs']} PR fusionadas",
        "",
        f"- Runs: {s['runs']} ({s['green_runs']} verdes, {s['red_runs']} rojos)",
        f"- Mediana de CI verde: {s['median_green_min']:.2f} min (p90 {s['p90_green_min']:.2f} min)",
        f"- Camino crítico (job más lento): {cp['job']}, mediana {cp['median_s']} s "
        f"(el más lento en {cp['slowest_in_runs']} de {s['green_runs']} runs verdes)",
        "",
        "## Por job (mediana, CI verde)",
        "",
        "| Job | Runs | Mediana s | Máx s |",
        "|---|---|---|---|",
    ]
    out += [f"| {k} | {v['runs']} | {v['median_s']} | {v['max_s']} |" for k, v in rep["jobs"].items()]
    out += ["", f"## Reparto del job {BATS_JOB} (mediana)", "",
            "| Parte | s | % |", "|---|---|---|"]
    tot = sp["total_s"] or 1
    for label, key in (("Preparación", "prep_s"), ("Suites fijas", "fixed_s"),
                       ("Selección dinámica", "select_s"), ("Calidad y escaneos", "quality_s")):
        out.append(f"| {label} | {sp[key]} | {100 * sp[key] / tot:.1f} |")
    out += ["", "## Pasos mayores del job BATS (mediana s)", "", "| Paso | s |", "|---|---|"]
    out += [f"| {k} | {v['median_s']} |" for k, v in list(rep["steps"].items())[:10]]
    return "\n".join(out) + "\n"


def _gh_json(args: list[str]):
    r = subprocess.run(["gh", *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"gh {' '.join(args[:2])} falló: {r.stderr.strip()[:300]}")
    return json.loads(r.stdout or "null")


def collect(repo: str | None, last: int) -> dict:
    """Recoge las N últimas PR fusionadas con `gh pr list` + `gh api` (jobs por run)."""
    base = ["--repo", repo] if repo else []
    prs = _gh_json(["pr", "list", *base, "--state", "merged", "--limit", str(last),
                    "--json", "number,mergedAt,headRefName"])
    if not repo:
        repo = _gh_json(["repo", "view", "--json", "nameWithOwner"])["nameWithOwner"]
    out = []
    for p in prs:
        wr = _gh_json(["api", f"repos/{repo}/actions/runs?branch={p['headRefName']}&per_page=100"])
        runs = []
        for r in wr.get("workflow_runs", []):
            if r["name"] != CI_WORKFLOW:
                continue
            jobs = _gh_json(["api", f"repos/{repo}/actions/runs/{r['id']}/jobs?per_page=100"])
            runs.append({k: r.get(k) for k in ("id", "name", "conclusion", "head_sha", "run_attempt",
                                               "run_started_at", "updated_at")}
                        | {"jobs": jobs.get("jobs", [])})
        out.append({"number": p["number"], "mergedAt": p["mergedAt"], "runs": runs})
    return {"repo": repo, "prs": out}


def main() -> int:
    ap = argparse.ArgumentParser(description="Informe de duración de CI (SE-361)")
    ap.add_argument("--runs", help="JSON de entrada (fixture o caché); sin él, recoge con gh")
    ap.add_argument("--collect-to", help="guarda lo recogido con gh en este fichero")
    ap.add_argument("--repo")
    ap.add_argument("--last", type=int, default=30)
    ap.add_argument("--format", choices=("json", "markdown"), default="markdown")
    a = ap.parse_args()

    try:
        if a.runs:
            p = Path(a.runs)
            if not p.is_file():
                print(f"ci-duration: el fichero {a.runs} no existe", file=sys.stderr)
                return 2
            data = json.loads(p.read_text(encoding="utf-8"))
        else:
            data = collect(a.repo, a.last)
            if a.collect_to:
                Path(a.collect_to).write_text(json.dumps(data), encoding="utf-8")
    except (RuntimeError, FileNotFoundError, json.JSONDecodeError) as e:
        print(f"ci-duration: no se pudo obtener los datos (gh): {e}", file=sys.stderr)
        return 1

    rep = build_report(data, a.last)
    print(json.dumps(rep, indent=2) if a.format == "json" else to_markdown(rep), end="\n" if a.format == "json" else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
